import Foundation
import Combine
import FirebaseAuth
import FirebaseFirestore
import SwiftUI
import UIKit

extension Notification.Name {
    static let authSessionRoutingMayResume = Notification.Name("AuthSessionRoutingMayResume")
}

struct AppSessionUser {
    let uid: String
    let email: String?
    let role: AppUserRole
}

struct PendingVerificationSession {
    let uid: String
    let email: String?
}

@MainActor
final class AuthSessionTransitionCoordinator {
    static let shared = AuthSessionTransitionCoordinator()

    var suppressSessionRouting = false

    func resumeSessionRouting() {
        suppressSessionRouting = false
        NotificationCenter.default.post(name: .authSessionRoutingMayResume, object: nil)
    }

    private init() {}
}

@MainActor
final class SessionManager: ObservableObject {
    enum SessionState {
        case loading
        case signedOut
        case verificationRequired(PendingVerificationSession)
        case signedIn(AppSessionUser)
        case error(String)
    }

    @Published private(set) var state: SessionState = .loading
    private var authHandle: AuthStateDidChangeListenerHandle?
    private var startupFallbackTask: Task<Void, Never>?
    private var fcmTokenObserver: NSObjectProtocol?
    private var voipTokenObserver: NSObjectProtocol?
    private var didBecomeActiveObserver: NSObjectProtocol?
    private var sessionRoutingResumeObserver: NSObjectProtocol?
    private var incomingCallListeners: [ListenerRegistration] = []
    private var userDocumentListener: ListenerRegistration?
    private var observedUserDocumentSignature: String?
    private var observedUserDocumentUid: String?
    private var incomingReceiverCallSessionIds: Set<String> = []
    private var incomingParticipantCallSessionIds: Set<String> = []
    private var seenIncomingCallSessionIds: Set<String> = []
    private var incomingCallListenerUid: String?
    private var incomingCallListenerRetryTask: Task<Void, Never>?
    private var presenceHeartbeatTask: Task<Void, Never>?
    private var currentScenePhase: ScenePhase = .background

    private static let pendingFcmTokenDefaultsKey = "pendingFcmTokenVolunteersApp"
    private static let pendingVoipTokenDefaultsKey = "pendingApnsVoipTokenVolunteersApp"

    init() {
        fcmTokenObserver = NotificationCenter.default.addObserver(
            forName: .fcmTokenUpdated,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self else { return }
            guard let token = notification.userInfo?["token"] as? String,
                  !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            Task { await self.persistFCMTokenIfPossible(token) }
        }
        voipTokenObserver = NotificationCenter.default.addObserver(
            forName: .voipPushTokenUpdated,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self else { return }
            let raw = (notification.userInfo?["token"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            Task {
                if raw.isEmpty {
                    await PushTokenRegistrationService.clearServerVoipToken()
                } else {
                    await self.persistVoipTokenIfPossible(raw)
                }
            }
        }
        didBecomeActiveObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { await self.ensureRealtimeSocialInboxReady() }
        }
        sessionRoutingResumeObserver = NotificationCenter.default.addObserver(
            forName: .authSessionRoutingMayResume,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { await self.handleAuthChange(AuthService.shared.currentUser) }
        }
        start()
    }

    deinit {
        if let authHandle {
            Auth.auth().removeStateDidChangeListener(authHandle)
        }
        startupFallbackTask?.cancel()
        presenceHeartbeatTask?.cancel()
        if let fcmTokenObserver {
            NotificationCenter.default.removeObserver(fcmTokenObserver)
        }
        if let voipTokenObserver {
            NotificationCenter.default.removeObserver(voipTokenObserver)
        }
        if let didBecomeActiveObserver {
            NotificationCenter.default.removeObserver(didBecomeActiveObserver)
        }
        if let sessionRoutingResumeObserver {
            NotificationCenter.default.removeObserver(sessionRoutingResumeObserver)
        }
    }

    func start() {
        guard authHandle == nil else { return }
        if AuthService.shared.currentUser == nil {
            state = .signedOut
        }
        scheduleStartupFallback()
        authHandle = AuthService.shared.observeAuthState { [weak self] user in
            guard let self else { return }
            Task { await self.handleAuthChange(user) }
        }
        if let currentUser = AuthService.shared.currentUser {
            Task { await handleAuthChange(currentUser) }
        }
    }

    /// Session Error Retry: `start()` is a no-op once the auth listener exists.
    func retryFailedBootstrap() {
        state = .loading
        scheduleStartupFallback()
        Task { await handleAuthChange(AuthService.shared.currentUser) }
    }

    func refreshCurrentUserState() async {
        await handleAuthChange(AuthService.shared.currentUser)
    }

    /// Keeps VoIP/FCM routing and incoming-call listeners alive for every signed-in role.
    func ensureRealtimeSocialInboxReady() async {
        guard case .signedIn(let user) = state else { return }
        startIncomingCallListenerIfNeeded(uid: user.uid)
        // Re-surface any live ringing session after unlock / resume (listeners can miss
        // events while the process is suspended behind the lock screen).
        await surfaceRingingCallSessions(uid: user.uid)
        await flushPendingFCMToken()
        await flushPendingVoipToken()
        await PushTokenRefreshService.republishCurrentPushTokens()
    }

    /// One-shot server read for `ringing` sessions so CallKit can still ring after the
    /// device wakes, even if the push only showed a banner while suspended.
    private func surfaceRingingCallSessions(uid: String) async {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return }

        let db = Firestore.firestore()
        let queries: [Query] = [
            db.collection(FirestoreCollection.callSessions.rawValue)
                .whereField("receiverId", isEqualTo: cleanUid)
                .whereField("status", isEqualTo: "ringing")
                .limit(to: 4),
            db.collection(FirestoreCollection.callSessions.rawValue)
                .whereField("participantIds", arrayContains: cleanUid)
                .whereField("status", isEqualTo: "ringing")
                .limit(to: 4),
        ]

        var docsById: [String: QueryDocumentSnapshot] = [:]
        for query in queries {
            guard let snapshot = try? await query.getDocuments(source: .server) else { continue }
            for doc in snapshot.documents {
                docsById[doc.documentID] = doc
            }
        }

        let ordered = docsById.values.sorted {
            let left = incomingCallReferenceDate(from: $0.data()) ?? .distantPast
            let right = incomingCallReferenceDate(from: $1.data()) ?? .distantPast
            return left > right
        }

        for doc in ordered {
            guard let sessionId = incomingCallSessionIdToSurface(from: doc, currentUid: cleanUid) else {
                continue
            }
            if CallKitIncomingCallCoordinator.shared.isTrackingIncomingCall(callId: sessionId) {
                continue
            }
            if ActiveCallCoordinator.shared.hasActiveCall {
                break
            }
            routeIncomingCallFromFirestore(for: doc, sessionId: sessionId, receiverId: cleanUid)
            break
        }
    }

    private func handleAuthChange(_ user: User?) async {
        guard let user else {
            startupFallbackTask?.cancel()
            presenceHeartbeatTask?.cancel()
            presenceHeartbeatTask = nil
            removeIncomingCallListeners()
            removeUserDocumentListener()
            seenIncomingCallSessionIds.removeAll()
            state = .signedOut
            return
        }

        if AuthSessionTransitionCoordinator.shared.suppressSessionRouting {
            // During transient sign-in sessions (verification actions), we intentionally avoid
            // routing the app. Ensure the startup fallback doesn't race and force-sign-out UI.
            startupFallbackTask?.cancel()
            return
        }

        let cleanUid = user.uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let isRefreshingSignedInUser: Bool = {
            if case .signedIn(let current) = state {
                return current.uid.trimmingCharacters(in: .whitespacesAndNewlines) == cleanUid
            }
            return false
        }()
        if !isRefreshingSignedInUser {
            state = .loading
        }
        let verificationSession = PendingVerificationSession(uid: user.uid, email: user.email)
        do {
            let (effectiveUser, userDoc, emailVerified, phoneVerified) =
                try await resolveVerificationState(for: user)
            if !isCurrentPhoneSession(userDoc.data() ?? [:]) {
                signOutBecauseAnotherPhoneBecameActive()
                return
            }
            if !emailVerified && !phoneVerified {
                startupFallbackTask?.cancel()
                startUserDocumentListenerIfNeeded(uid: effectiveUser.uid)
                state = .verificationRequired(
                    PendingVerificationSession(uid: effectiveUser.uid, email: effectiveUser.email)
                )
                return
            }
            let role = try await resolveRole(uid: effectiveUser.uid, prefetchedUserDoc: userDoc)
            startupFallbackTask?.cancel()
            startUserDocumentListenerIfNeeded(uid: effectiveUser.uid)
            state = .signedIn(
                AppSessionUser(uid: effectiveUser.uid, email: effectiveUser.email, role: role)
            )
            updatePresenceState(uid: effectiveUser.uid, isOnline: true)
            if currentScenePhase == .active {
                startPresenceHeartbeatIfNeeded(uid: effectiveUser.uid)
            }
            await ensureRealtimeSocialInboxReady()
        } catch {
            if isPermissionDeniedError(error) {
                let refreshedUser = await refreshedAuthUserIfPossible(user) ?? user
                // users/{uid} unreadable: Auth emailVerified is the only gate we have.
                // Phone-verified members normally can read their user doc after rules heal.
                if !refreshedUser.isEmailVerified {
                    startupFallbackTask?.cancel()
                    startUserDocumentListenerIfNeeded(uid: refreshedUser.uid)
                    state = .verificationRequired(
                        PendingVerificationSession(uid: refreshedUser.uid, email: refreshedUser.email)
                    )
                    return
                }
                let fallbackRole = await inferRoleWhenUserDocRestricted(uid: refreshedUser.uid)
                startupFallbackTask?.cancel()
                startUserDocumentListenerIfNeeded(uid: refreshedUser.uid)
                state = .signedIn(
                    AppSessionUser(uid: refreshedUser.uid, email: refreshedUser.email, role: fallbackRole)
                )
                updatePresenceState(uid: refreshedUser.uid, isOnline: true)
                if currentScenePhase == .active {
                    startPresenceHeartbeatIfNeeded(uid: refreshedUser.uid)
                }
                await ensureRealtimeSocialInboxReady()
                return
            }
            startupFallbackTask?.cancel()
            state = .error(AppErrorMapper.message(from: error))
        }
    }

    private func startUserDocumentListenerIfNeeded(uid: String) {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return }
        if observedUserDocumentUid != cleanUid {
            removeUserDocumentListener()
        }
        guard userDocumentListener == nil else { return }

        observedUserDocumentUid = cleanUid
        userDocumentListener = Firestore.firestore()
            .collection("users")
            .document(cleanUid)
            .addSnapshotListener { [weak self] snapshot, error in
                guard let self else { return }
                if error != nil { return }
                guard let data = snapshot?.data() else { return }
                Task { @MainActor in
                    if !self.isCurrentPhoneSession(data) {
                        self.signOutBecauseAnotherPhoneBecameActive()
                        return
                    }
                    let signature = self.sessionRoutingSignature(from: data)
                    guard signature != self.observedUserDocumentSignature else { return }
                    self.observedUserDocumentSignature = signature
                    await self.handleAuthChange(AuthService.shared.currentUser)
                }
            }
    }

    private func removeUserDocumentListener() {
        userDocumentListener?.remove()
        userDocumentListener = nil
        observedUserDocumentSignature = nil
        observedUserDocumentUid = nil
    }

    private func sessionRoutingSignature(from data: [String: Any]) -> String {
        let role = normalizedRoleField(data["role"] as? String) ?? ""
        let userRole = normalizedRoleField(data["userRole"] as? String) ?? ""
        let userType = normalizedRoleField(data["userType"] as? String) ?? ""
        let profileStatus = normalizedRoleField(data["profileStatus"] as? String) ?? ""
        let staffOnboardingStatus = normalizedRoleField(data["staffOnboardingStatus"] as? String) ?? ""
        let phoneVerified = (data["phoneVerified"] as? Bool) == true ? "1" : "0"
        let emailVerifiedAt = (data["emailVerifiedAt"] as? Timestamp)?.seconds.description ?? ""
        let phoneVerifiedAt = (data["phoneVerifiedAt"] as? Timestamp)?.seconds.description ?? ""
        let mobileMoneyPhoneOtpVerifiedAt =
            (data["mobileMoneyPhoneOtpVerifiedAt"] as? Timestamp)?.seconds.description ?? ""
        let activeDeviceId = (data["activeDeviceId"] as? String) ?? ""

        return [
            role,
            userRole,
            userType,
            profileStatus,
            staffOnboardingStatus,
            phoneVerified,
            emailVerifiedAt,
            phoneVerifiedAt,
            mobileMoneyPhoneOtpVerifiedAt,
            activeDeviceId,
        ].joined(separator: "|")
    }

    private func isCurrentPhoneSession(_ data: [String: Any]) -> Bool {
        let activeDeviceId = (data["activeDeviceId"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return activeDeviceId.isEmpty || activeDeviceId == DeviceSessionIdentity.identifier
    }

    private func signOutBecauseAnotherPhoneBecameActive() {
        ChatSoundEffects.shared.stopCallRing()
        ActiveCallCoordinator.shared.dismiss()
        removeIncomingCallListeners()
        removeUserDocumentListener()
        presenceHeartbeatTask?.cancel()
        presenceHeartbeatTask = nil
        try? AuthService.shared.signOut()
    }

    private func resolveVerificationState(
        for user: User
    ) async throws -> (User, DocumentSnapshot, Bool, Bool) {
        let cachedDoc = try await loadUserDocument(uid: user.uid)
        let cachedEmailVerified = isEmailVerified(authUser: user, userDoc: cachedDoc)
        let cachedPhoneVerified = isPhoneVerified(cachedDoc)
        if cachedEmailVerified || cachedPhoneVerified {
            return (user, cachedDoc, cachedEmailVerified, cachedPhoneVerified)
        }

        let refreshedUser = await refreshedAuthUserIfPossible(user) ?? user
        let serverDoc = try await loadUserDocumentFromServer(uid: user.uid)
        let serverEmailVerified = isEmailVerified(authUser: refreshedUser, userDoc: serverDoc)
        let serverPhoneVerified = isPhoneVerified(serverDoc)
        return (refreshedUser, serverDoc, serverEmailVerified, serverPhoneVerified)
    }

    func updatePresence(from phase: ScenePhase) {
        currentScenePhase = phase
        guard let uid = AuthService.shared.currentUser?.uid.trimmingCharacters(in: .whitespacesAndNewlines),
              !uid.isEmpty else { return }
        switch phase {
        case .active:
            updatePresenceState(uid: uid, isOnline: true)
            startPresenceHeartbeatIfNeeded(uid: uid)
        case .inactive, .background:
            presenceHeartbeatTask?.cancel()
            presenceHeartbeatTask = nil
            updatePresenceState(uid: uid, isOnline: false)
        @unknown default:
            break
        }
    }

    private func updatePresenceState(uid: String, isOnline: Bool) {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return }
        Task { [cleanUid] in
            do {
                try await Firestore.firestore()
                    .collection("users")
                    .document(cleanUid)
                    .updateData(
                        [
                            "presenceState": isOnline ? "online" : "offline",
                            "lastActiveAt": FieldValue.serverTimestamp(),
                        ]
                    )
            } catch {
                return
            }
        }
    }

    private func startPresenceHeartbeatIfNeeded(uid: String) {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return }
        presenceHeartbeatTask?.cancel()
        presenceHeartbeatTask = Task { [weak self, cleanUid] in
            guard let self else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30 * 1_000_000_000)
                guard !Task.isCancelled else { break }
                guard self.currentScenePhase == .active else { break }
                guard AuthService.shared.currentUser?.uid.trimmingCharacters(in: .whitespacesAndNewlines) == cleanUid else { break }
                self.updatePresenceState(uid: cleanUid, isOnline: true)
            }
        }
    }

    private func startIncomingCallListenerIfNeeded(uid: String) {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return }
        if incomingCallListenerUid == cleanUid, !incomingCallListeners.isEmpty {
            return
        }

        incomingCallListenerRetryTask?.cancel()
        incomingCallListenerRetryTask = nil
        incomingCallListenerUid = cleanUid

        // Reset any existing listener when user changes.
        removeIncomingCallListeners(keepUid: cleanUid)
        seenIncomingCallSessionIds.removeAll()

        let db = Firestore.firestore()
        let receiverListener = db.collection(FirestoreCollection.callSessions.rawValue)
            .whereField("receiverId", isEqualTo: cleanUid)
            .whereField("status", isEqualTo: "ringing")
            .addSnapshotListener { snapshot, error in
                self.handleIncomingCallSnapshot(
                    snapshot: snapshot,
                    error: error,
                    currentUid: cleanUid,
                    source: .receiver
                )
            }
        let participantListener = db.collection(FirestoreCollection.callSessions.rawValue)
            .whereField("participantIds", arrayContains: cleanUid)
            .whereField("status", isEqualTo: "ringing")
            .addSnapshotListener { snapshot, error in
                self.handleIncomingCallSnapshot(
                    snapshot: snapshot,
                    error: error,
                    currentUid: cleanUid,
                    source: .participant
                )
            }
        incomingCallListeners = [receiverListener, participantListener]
    }

    private enum IncomingCallListenerSource {
        case receiver
        case participant
    }

    private func handleIncomingCallSnapshot(
        snapshot: QuerySnapshot?,
        error: Error?,
        currentUid: String,
        source: IncomingCallListenerSource
    ) {
        if let error {
            #if DEBUG
            print("Incoming call listener error (\(source)): \(error.localizedDescription)")
            #endif
            scheduleIncomingCallListenerRetry(for: currentUid)
            return
        }
        guard let snapshot else { return }

        // Both listeners query status == "ringing", so a removal means the call stopped ringing.
        for change in snapshot.documentChanges where change.type == .removed {
            endCallKitRingIfSessionFinished(sessionId: change.document.documentID)
        }

        let surfaceableDocs = snapshot.documents
            .compactMap { doc -> (QueryDocumentSnapshot, Date)? in
                guard let sessionId = incomingCallSessionIdToSurface(from: doc, currentUid: currentUid),
                      !sessionId.isEmpty else {
                    return nil
                }
                return (doc, incomingCallReferenceDate(from: doc.data()) ?? .distantPast)
            }
            .sorted { lhs, rhs in lhs.1 > rhs.1 }

        let surfaceableIds = Set(
            surfaceableDocs.map { $0.0.documentID.trimmingCharacters(in: .whitespacesAndNewlines) }
        )
        seenIncomingCallSessionIds = seenIncomingCallSessionIds.intersection(surfaceableIds)

        updateIncomingCallSessionIds(surfaceableIds, source: source)

        for (doc, _) in surfaceableDocs {
            let sessionId = doc.documentID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard seenIncomingCallSessionIds.insert(sessionId).inserted else { continue }
            routeIncomingCallFromFirestore(for: doc, sessionId: sessionId, receiverId: currentUid)
            break
        }
    }

    private func incomingCallSessionIdToSurface(from doc: QueryDocumentSnapshot, currentUid: String) -> String? {
        let data = doc.data()
        let cleanUid = currentUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let sessionId = doc.documentID.trimmingCharacters(in: .whitespacesAndNewlines)
        let status = ((data["status"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let callerId = ((data["callerId"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let chatId = ((data["chatId"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !sessionId.isEmpty, !chatId.isEmpty, status == "ringing", callerId != cleanUid else {
            return nil
        }
        if let referenceDate = incomingCallReferenceDate(from: data),
           Date().timeIntervalSince(referenceDate) > 90.0 {
            return nil
        }

        let accepted = normalizedStringArray(data["acceptedParticipantIds"])
        let declined = normalizedStringArray(data["declinedParticipantIds"])
        let ended = normalizedStringArray(data["endedParticipantIds"])
        guard !accepted.contains(cleanUid), !declined.contains(cleanUid), !ended.contains(cleanUid) else {
            return nil
        }

        return sessionId
    }

    private func incomingCallReferenceDate(from data: [String: Any]) -> Date? {
        ((data["updatedAt"] as? Timestamp) ?? (data["createdAt"] as? Timestamp))?.dateValue()
    }

    private func normalizedStringArray(_ value: Any?) -> [String] {
        guard let raw = value as? [Any] else { return [] }
        return raw.compactMap { entry in
            guard let text = entry as? String else { return nil }
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? nil : clean
        }
    }

    private func updateIncomingCallSessionIds(_ ids: Set<String>, source: IncomingCallListenerSource) {
        switch source {
        case .receiver:
            incomingReceiverCallSessionIds = ids
        case .participant:
            incomingParticipantCallSessionIds = ids
        }

        if incomingReceiverCallSessionIds.union(incomingParticipantCallSessionIds).isEmpty {
            ChatSoundEffects.shared.stopCallRing()
        }
    }

    /// The cancel push can be dropped or arrive late; the session document is the source of truth
    /// for a caller who hung up while this phone was still ringing.
    private func endCallKitRingIfSessionFinished(sessionId: String) {
        guard CallKitIncomingCallCoordinator.shared.isTrackingIncomingCall(callId: sessionId),
              ActiveCallCoordinator.shared.activeCall?.id != sessionId else { return }
        Task { @MainActor in
            guard let snapshot = try? await Firestore.firestore()
                .collection(FirestoreCollection.callSessions.rawValue)
                .document(sessionId)
                .getDocument(source: .server) else { return }
            let status = ((snapshot.data()?["status"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard !snapshot.exists || ["ended", "declined", "missed"].contains(status),
                  ActiveCallCoordinator.shared.activeCall?.id != sessionId else { return }
            CallKitIncomingCallCoordinator.shared.reportCallEnded(sessionId: sessionId)
        }
    }

    private func routeIncomingCallFromFirestore(for doc: QueryDocumentSnapshot, sessionId: String, receiverId: String) {
        let data = doc.data()
        let chatId = ((data["chatId"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !chatId.isEmpty else { return }

        let cleanReceiverId = receiverId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanReceiverId.isEmpty else { return }

        let callerId = ((data["callerId"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let callerName = ((data["callerName"] as? String) ?? "Incoming call")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let callType = ((data["callType"] as? String) ?? "audio")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let channelName = (((data["agoraChannelName"] as? String) ?? (data["channelName"] as? String)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Reuse the same push/CallKit path as VoIP + FCM so duplicate rings are deduped centrally.
        IncomingPushDispatchCoordinator.handleRemotePayload([
            "type": "incoming_call",
            "receiverId": cleanReceiverId,
            "chatId": chatId,
            "callId": sessionId,
            "sessionId": sessionId,
            "callSessionId": sessionId,
            "callerId": callerId,
            "callerName": callerName.isEmpty ? "Incoming call" : callerName,
            "callType": callType.isEmpty ? "audio" : callType,
            "agoraChannelName": channelName,
            "channelName": channelName,
        ], completion: nil)
    }

    private func removeIncomingCallListeners(keepUid: String? = nil) {
        incomingCallListenerRetryTask?.cancel()
        incomingCallListenerRetryTask = nil
        for listener in incomingCallListeners {
            listener.remove()
        }
        incomingCallListeners.removeAll()
        incomingReceiverCallSessionIds.removeAll()
        incomingParticipantCallSessionIds.removeAll()
        if keepUid == nil {
            incomingCallListenerUid = nil
        }
    }

    private func scheduleIncomingCallListenerRetry(for uid: String) {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return }
        incomingCallListenerRetryTask?.cancel()
        incomingCallListenerRetryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, let self else { return }
            guard case .signedIn(let user) = self.state,
                  user.uid.trimmingCharacters(in: .whitespacesAndNewlines) == cleanUid else {
                return
            }
            self.incomingCallListenerUid = nil
            self.startIncomingCallListenerIfNeeded(uid: cleanUid)
        }
    }

    private func scheduleStartupFallback() {
        startupFallbackTask?.cancel()
        startupFallbackTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if Task.isCancelled { return }
            if AuthSessionTransitionCoordinator.shared.suppressSessionRouting { return }
            if Auth.auth().currentUser != nil { return }
            if ActiveCallCoordinator.shared.isCallFlowActive { return }
            if case .loading = self.state {
                self.state = .signedOut
            }
        }
    }

    private func loadUserDocument(uid: String) async throws -> DocumentSnapshot {
        let ref = Firestore.firestore().collection("users").document(uid)
        if let cached = try? await ref.getDocument(source: .cache), cached.exists {
            return cached
        }
        return try await ref.getDocument()
    }

    private func loadUserDocumentFromServer(uid: String) async throws -> DocumentSnapshot {
        try await Firestore.firestore()
            .collection("users")
            .document(uid)
            .getDocument(source: .server)
    }

    private func refreshedAuthUserIfPossible(_ user: User) async -> User? {
        do {
            try await user.reload()
            return AuthService.shared.currentUser ?? user
        } catch {
            return nil
        }
    }

    private func isEmailVerified(authUser: User, userDoc: DocumentSnapshot) -> Bool {
        if authUser.isEmailVerified { return true }
        if (userDoc.get("emailVerifiedAt") as? Timestamp) != nil { return true }
        return false
    }

    private func inferRoleWhenUserDocRestricted(uid: String) async -> AppUserRole {
        await UserRoleResolver.resolve(uid: uid, userData: [:], db: Firestore.firestore())
    }

    private func isPermissionDeniedError(_ error: Error) -> Bool {
        let message = (error as NSError).localizedDescription.lowercased()
        return message.contains("permission_denied") || message.contains("insufficient permissions")
    }

    private func resolveRole(uid: String, prefetchedUserDoc: DocumentSnapshot? = nil) async throws -> AppUserRole {
        let db = Firestore.firestore()
        let userRef = db.collection("users").document(uid)

        let userDoc: DocumentSnapshot
        if let serverDoc = try? await userRef.getDocument(source: .server), serverDoc.exists {
            userDoc = serverDoc
        } else if let prefetchedUserDoc, prefetchedUserDoc.exists {
            userDoc = prefetchedUserDoc
        } else {
            userDoc = try await userRef.getDocument()
        }

        let data = userDoc.data() ?? [:]
        let resolved = await UserRoleResolver.resolve(uid: uid, userData: data, db: db)
        await syncCanonicalRoleIfNeeded(
            userRef: userRef,
            data: data,
            role: resolved
        )
        return resolved
    }

    /// Account unlock only. Funding/recipient MM OTPs set `mobileMoneyPhoneOtpVerifiedAt`
    /// without proving the profile phone — those must not open the main app.
    private func isPhoneVerified(_ userDoc: DocumentSnapshot) -> Bool {
        if (userDoc.get("phoneVerified") as? Bool) == true { return true }
        if (userDoc.get("phoneVerifiedAt") as? Timestamp) != nil { return true }
        return false
    }

    private func syncCanonicalRoleIfNeeded(
        userRef: DocumentReference,
        data: [String: Any],
        role: AppUserRole
    ) async {
        // Mirror Android rules: client should not mutate role fields during session resolution.
        _ = userRef
        _ = data
        _ = role
        return
    }

    private func normalizedRoleField(_ value: String?) -> String? {
        value?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
    }

    private func flushPendingFCMToken() async {
        let pending = UserDefaults.standard.string(forKey: Self.pendingFcmTokenDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !pending.isEmpty else { return }
        await persistFCMTokenIfPossible(pending)
    }

    private func flushPendingVoipToken() async {
        let pending = UserDefaults.standard.string(forKey: Self.pendingVoipTokenDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !pending.isEmpty {
            await persistVoipTokenIfPossible(pending)
        }
    }

    private func persistVoipTokenIfPossible(_ tokenHex: String) async {
        let cleanHex = tokenHex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHex.isEmpty, cleanHex.count >= 32 else {
            // Ignore PushKit invalidate callbacks — re-login uses `republishCachedVoipToken()`.
            return
        }

        guard let uid = AuthService.shared.currentUser?.uid.trimmingCharacters(in: .whitespacesAndNewlines),
              !uid.isEmpty else {
            UserDefaults.standard.set(cleanHex, forKey: Self.pendingVoipTokenDefaultsKey)
            return
        }

        do {
            _ = try await FunctionsService.shared.callMap(
                function: .registerUserPushTokens,
                data: [
                    "apnsVoipToken": cleanHex,
                    "apnsVoipUsesSandbox": PushTokenEnvironment.voipUsesSandboxPayloadValue,
                    "deviceId": DeviceSessionIdentity.identifier,
                    "platform": "ios",
                ],
                requiresAppCheck: true
            )
            UserDefaults.standard.removeObject(forKey: Self.pendingVoipTokenDefaultsKey)
            #if DEBUG
            print("VoIP token registered for uid \(uid.prefix(8))… (\(cleanHex.count) hex chars)")
            #endif
        } catch {
            UserDefaults.standard.set(cleanHex, forKey: Self.pendingVoipTokenDefaultsKey)
            #if DEBUG
            print("VoIP token persist failed: \(error.localizedDescription)")
            #endif
        }
    }

    private func persistFCMTokenIfPossible(_ token: String) async {
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty else { return }

        guard let uid = AuthService.shared.currentUser?.uid.trimmingCharacters(in: .whitespacesAndNewlines),
              !uid.isEmpty else {
            UserDefaults.standard.set(cleanToken, forKey: Self.pendingFcmTokenDefaultsKey)
            return
        }

        do {
            _ = try await FunctionsService.shared.callMap(
                function: .registerUserPushTokens,
                data: [
                    "fcmToken": cleanToken,
                    "deviceId": DeviceSessionIdentity.identifier,
                    "platform": "ios",
                ],
                requiresAppCheck: true
            )
            UserDefaults.standard.removeObject(forKey: Self.pendingFcmTokenDefaultsKey)
        } catch {
            UserDefaults.standard.set(cleanToken, forKey: Self.pendingFcmTokenDefaultsKey)
            #if DEBUG
            print("FCM token persist failed: \(error.localizedDescription)")
            #endif
        }
    }
}
