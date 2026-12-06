import Foundation
import Observation
import FirebaseFirestore
import UIKit
import SwiftUI

enum DateGateResult {
    case proceed
    case requireAge
    case requirePreferences
    case accessDenied
}

enum BlindGenderFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case male = "Male"
    case female = "Female"
    case other = "Other"

    var id: String { rawValue }

    var targetRawValue: String? {
        switch self {
        case .all:
            return nil
        case .male:
            return DatingGender.male.rawValue
        case .female:
            return DatingGender.female.rawValue
        case .other:
            return DatingGender.other.rawValue
        }
    }
}

@MainActor
@Observable
final class DateHubViewModel {
    var isLoading = false
    var errorMessage: String?
    var statusMessage: String?
    var hasVerifiedAge = false
    var canAccessDating = true
    var isBlindDateEnabled = true
    var selectedAge: Int = 0

    // Dating Loop state
    var datingProfiles: [DatingProfileRecord] = []
    var myDatingProfile: DatingProfileRecord?
    var profileName = ""
    var profileBio = ""
    var profilePhone = ""
    var profileCountry = CountryDirectory.defaultGlobalCountry
    var profileGender: DatingGender = .other
    var profileLookingFor: DatingLookingFor = .everyone
    var existingDatingImageUrls: [String] = []
    var datingSearchQuery = ""
    var datingGenderFilter: BlindGenderFilter = .all
    var datingCountryFilter = ""
    var datingRequiresPhotos = false
    var sentDatingLikes: [String: DatingLoopInviteState] = [:]
    var sendingDatingLikeIds: Set<String> = []
    var sentBlindInvitations: [String: BlindDateInviteState] = [:]
    var sendingBlindInvitationIds: Set<String> = []
    var profileSaveUploadProgress: (completed: Int, total: Int)?
    var pendingDatingPhotoCount = 0
    var profileBirthDate: Date?
    /// Signup birthdate. When present it drives the public age and the editor shows it read-only.
    var accountBirthDate: Date?
    var profileRelationshipGoal: DatingRelationshipGoal?
    var profileInterests: [String] = []
    var profilePrompts: [DatingPrompt] = []
    var profileJobTitle = ""
    var profileSchool = ""
    var datingMinAge = DatingProfileCatalog.minimumAge
    var datingMaxAge = DatingProfileCatalog.maximumAge
    var sentSuperLikeDates: [String: Date] = [:]
    var receivedSuperLikerIds: Set<String> = []

    // Blind Date state
    var blindStatus: BlindDateUserStatusRecord = .notJoined
    var isStaffExempt = false
    var blindProfiles: [BlindDateProfileRecord] = []
    var filteredBlindProfiles: [BlindDateProfileRecord] = []
    var receivedInvitations: [BlindDateInvitationRecord] = []
    var sentInvitations: [BlindDateInvitationRecord] = []
    var invitationTimeline: [BlindDateTimelineItemRecord] = []
    var blindSearchQuery = ""
    var blindGenderFilter: BlindGenderFilter = .all
    var existingBlindMediaUrls: [String] = []
    var blindProfileSaveUploadProgress: (completed: Int, total: Int)?
    var myBlindProfile: BlindDateProfileRecord?
    var matchedChatId: String?
    var blindFormerPartnerId: String?
    var blindMatchReleasedAt: Date?
    var blindDateFeeUsd: Double = 0.0
    var hasBlindCardFundingSource = false
    var blindDateCardFundingSourceLabel = "Add a saved card in Wallet > Payment Methods"
    var hasBlindMobileMoneyFundingSource = false
    var blindDateMobileMoneyFundingSourceLabel = "Add verified mobile money in Wallet > Payment Methods"
    var hasBlindPaymentPreview = false
    var blindMobileMoneyPaymentMethodId: String?
    var blindMobileMoneyLocalEstimate: String?
    var blindChatIdsByPartner: [String: String] = [:]
    var blindMatchedPartnerId: String?
    var blindPaymentDetail: String?
    var isBlindMobileMoneyPaymentPending = false
    var isProcessingBlindPayment = false
    /// Set after a Stripe checkout session starts; the view opens it and clears it.
    var blindCheckoutURL: URL?
    var partnerBlindStatuses: [String: BlindDateUserStatusRecord] = [:]
    var startingBlindChatIds: Set<String> = []
    var receivedDatingComments: [DatingCommentRecord] = []
    var sendingDatingCommentIds: Set<String> = []
    var blockedUserIds: Set<String> = []
    var datingLoopToastMessage: String?
    var passedDatingProfileIds: Set<String> = []
    private var datingPassHistory: [String] = []
    var receivedDatingLikes: [String: DatingLoopInviteState] = [:]
    var datingMatchCelebration: DatingMatchCelebration?
    private var resolvingMutualDatingLikeIds: Set<String> = []

    private let user: AppSessionUser
    private let repository = DateRepository()
    private let safetyRepository = UserSafetyRepository()
    private var datingProfilesListener: ListenerRegistration?
    private static let datingProfilesPageSize = 200
    private static let datingProfilesMaxLimit = 1000
    private var datingProfilesLimit = DateHubViewModel.datingProfilesPageSize
    private var datingProfilesHasMore = false
    private var sentInvitationsListener: ListenerRegistration?
    private var receivedInvitationsListener: ListenerRegistration?
    private let chatRepository = ChatRepository()
    private var datingLoopToastDismissToken = UUID()
    private var blindDateListeners: [ListenerRegistration] = []
    private var receivedCommentsListener: ListenerRegistration?
    private var blindOverviewRefreshTask: Task<Void, Never>?
    private(set) var hasLoadedBlindOverview = false
    var blindOverviewLoadError: String?
    private(set) var hasLoadedDatingProfiles = false
    /// While an editor is open, live profile snapshots must not overwrite unsaved form edits.
    var isProfileEditorOpen = false {
        didSet {
            guard oldValue, !isProfileEditorOpen, let mine = myDatingProfile else { return }
            applyMyProfileToForm(mine)
            existingBlindMediaUrls = mergedBlindGalleryMedia(dating: mine, blind: myBlindProfile)
        }
    }
    private var datingProfilesGeneration = 0
    private var celebratedMatchIds: Set<String> = []

    private var ageVerificationStorageKey: String {
        "dating.ageVerified.\(user.uid)"
    }

    private var datingPassedStorageKey: String {
        "dating.passedProfiles.\(user.uid)"
    }

    init(user: AppSessionUser) {
        self.user = user
        let storedPasses = UserDefaults.standard.stringArray(forKey: "dating.passedProfiles.\(user.uid)") ?? []
        passedDatingProfileIds = Set(storedPasses)
    }

    var isBlindDatePriceKnown: Bool {
        isStaffExempt || hasBlindPaymentPreview
    }

    /// An unknown price is treated as paid so the app never advertises a free pass it can't confirm.
    var blindDateRequiresPayment: Bool {
        !isStaffExempt && (!hasBlindPaymentPreview || blindDateFeeUsd > 0)
    }

    var blindDatePriceLabel: String {
        if isStaffExempt { return "Free" }
        guard hasBlindPaymentPreview else { return "—" }
        if blindDateFeeUsd <= 0 { return "Free" }
        return blindDateFeeUsd.formatted(.currency(code: "USD").precision(.fractionLength(0...2)))
    }

    /// "Unlock chat · $4.99", or just the action while the price is still loading.
    func blindDatePricedTitle(_ action: String) -> String {
        guard blindDateRequiresPayment, hasBlindPaymentPreview else { return action }
        return "\(action) · \(blindDatePriceLabel)"
    }

    var hasActiveBlindPass: Bool {
        blindStatus == .active
    }

    var blindDatePairings: [BlindDatePairing] {
        datingMatches
            .map { BlindDatePairing(profile: $0, stage: blindPairStage(for: $0.uid)) }
            .sorted { $0.stage.sortRank < $1.stage.sortRank }
    }

    /// Only a paid Blind Date chat counts as open; a Dating Loop match never unlocks chat by itself.
    func blindPairStage(for uid: String) -> BlindDatePairStage {
        if let chatId = blindChatIdsByPartner[uid] {
            return .chatReady(chatId: chatId)
        }
        switch blindStatus {
        case .active:
            break
        case .awaitingPayment:
            return .myPaymentProcessing
        case .notJoined, .matched, .expired:
            return .needsMyPass
        }
        if receivedInvitations.contains(where: {
            $0.senderId == uid && $0.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "pending"
        }) {
            return .partnerInvitedYou
        }
        if blindInviteState(for: uid) == .pending {
            return .invitedPartner
        }
        let partnerActive = partnerBlindStatuses[uid] == .active || blindProfiles.contains { $0.userId == uid }
        return partnerActive ? .readyToStart : .waitingForPartnerPass
    }

    var blindMatchedPartnerProfile: DatingProfileRecord? {
        guard let partnerId = blindMatchedPartnerId else { return nil }
        return datingProfiles.first { $0.uid == partnerId }
    }

    var blindMatchedPartnerName: String? {
        if let profile = blindMatchedPartnerProfile { return profile.displayName }
        guard let partnerId = blindMatchedPartnerId else { return nil }
        let invites = receivedInvitations + sentInvitations
        if let invite = invites.first(where: { $0.senderId == partnerId }), !invite.senderName.isEmpty {
            return invite.senderName
        }
        return invites.first(where: { $0.recipientId == partnerId })?.recipientName
    }

    func datingComment(from uid: String) -> DatingCommentRecord? {
        receivedDatingComments.first { $0.senderId == uid }
    }

    var visibleDatingComments: [DatingCommentRecord] {
        receivedDatingComments.filter { !blockedUserIds.contains($0.senderId) }
    }

    var canSendBlindDateInvitations: Bool {
        guard let partnerId = blindFormerPartnerId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !partnerId.isEmpty else {
            return true
        }
        guard let releasedAt = blindMatchReleasedAt else { return false }
        return Date().timeIntervalSince(releasedAt) >= (3 * 24 * 60 * 60)
    }

    func canSendBlindInvitation(to recipientId: String) -> Bool {
        canSendBlindDateInvitations && blindInviteState(for: recipientId).isActionEnabled
    }

    var blindMatchHoldStatusMessage: String? {
        guard !canSendBlindDateInvitations else { return nil }
        guard let releasedAt = blindMatchReleasedAt else {
            return "Waiting for your previous match partner to rejoin before you can send new Blind Date invitations."
        }
        let remaining = max(0, (3 * 24 * 60 * 60) - Date().timeIntervalSince(releasedAt))
        let days = Int(ceil(remaining / (24 * 60 * 60)))
        if days <= 0 {
            return "Your match hold has expired. Pull to refresh if new invitations are still blocked."
        }
        return "You can send new Blind Date invitations in about \(days) day\(days == 1 ? "" : "s") if your match partner has not rejoined."
    }

    static let blindDateMaxMediaCount = 12
    static let datingLoopMaxPhotoCount = 6

    static func isVideoMediaURL(_ url: String) -> Bool {
        let lower = url.lowercased()
        return lower.hasSuffix(".mp4")
            || lower.hasSuffix(".mov")
            || lower.hasSuffix(".m4v")
            || lower.contains("video")
    }

    var hasDatingProfile: Bool {
        myDatingProfile != nil
    }

    var hasBlindProfile: Bool {
        myBlindProfile != nil
    }

    var hasDatingPreferences: Bool {
        hasDatingProfile
    }

    var datingAccessDeniedMessage: String {
        "Dating Hub is only available to verified adult volunteer accounts."
    }

    var filteredDatingProfiles: [DatingProfileRecord] {
        let query = datingSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let genderRaw = datingGenderFilter.targetRawValue
        let countryFilter = datingCountryFilter.trimmingCharacters(in: .whitespacesAndNewlines)

        return datingProfiles.filter { profile in
            guard profile.uid != user.uid else { return false }
            guard !blockedUserIds.contains(profile.uid) else { return false }
            guard DatingPreferenceMatcher.isDatingLoopCompatible(
                viewerGender: profileGender,
                viewerLookingFor: profileLookingFor,
                profileGender: profile.gender,
                profileLookingFor: profile.lookingFor
            ) else {
                return false
            }
            if datingRequiresPhotos && profile.normalizedImageURLs.isEmpty {
                return false
            }
            if !query.isEmpty {
                let haystack = "\(profile.displayName) \(profile.bio) \(profile.country)".lowercased()
                guard haystack.contains(query) else { return false }
            }
            if profileLookingFor == .everyone, let genderRaw, profile.gender.uppercased() != genderRaw {
                return false
            }
            if !countryFilter.isEmpty, profile.country.trimmingCharacters(in: .whitespacesAndNewlines) != countryFilter {
                return false
            }
            if isDatingAgeFilterActive {
                guard let age = profile.age, age >= datingMinAge, age <= datingMaxAge else { return false }
            }
            return true
        }
    }

    /// Swipe deck order: preference matches the viewer has not liked or passed yet.
    var datingDeckProfiles: [DatingProfileRecord] {
        filteredDatingProfiles.filter { profile in
            !passedDatingProfileIds.contains(profile.uid)
                && datingInviteState(for: profile.uid) == .none
        }
    }

    var canUndoDatingPass: Bool {
        !datingPassHistory.isEmpty
    }

    var activeDatingFilterCount: Int {
        var count = 0
        if profileLookingFor == .everyone, datingGenderFilter != .all { count += 1 }
        if !datingCountryFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { count += 1 }
        if datingRequiresPhotos { count += 1 }
        if !datingSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { count += 1 }
        if isDatingAgeFilterActive { count += 1 }
        return count
    }

    var isDatingAgeFilterActive: Bool {
        datingMinAge > DatingProfileCatalog.minimumAge || datingMaxAge < DatingProfileCatalog.maximumAge
    }

    var superLikesRemainingToday: Int {
        let usedToday = sentSuperLikeDates.values.filter { Calendar.current.isDateInToday($0) }.count
        return max(0, DatingProfileCatalog.superLikesPerDay - usedToday)
    }

    func didSuperLike(_ uid: String) -> Bool {
        sentSuperLikeDates[uid] != nil
    }

    func superLikedMe(_ uid: String) -> Bool {
        receivedSuperLikerIds.contains(uid)
    }

    /// People whose like is still waiting on us; Super Likes first.
    var datingLikesYou: [DatingProfileRecord] {
        datingProfiles
            .filter { profile in
                profile.uid != user.uid
                    && !blockedUserIds.contains(profile.uid)
                    && !passedDatingProfileIds.contains(profile.uid)
                    && receivedDatingLikes[profile.uid]?.isPending == true
                    && !datingInviteState(for: profile.uid).isAccepted
            }
            .sorted { superLikedMe($0.uid) && !superLikedMe($1.uid) }
    }

    func passDatingProfile(_ profile: DatingProfileRecord) {
        guard passedDatingProfileIds.insert(profile.uid).inserted else { return }
        datingPassHistory.append(profile.uid)
        persistPassedDatingProfiles()
    }

    @discardableResult
    func undoLastDatingPass() -> String? {
        guard let uid = datingPassHistory.popLast() else { return nil }
        passedDatingProfileIds.remove(uid)
        persistPassedDatingProfiles()
        return uid
    }

    func resetDatingPasses() {
        passedDatingProfileIds.removeAll()
        datingPassHistory.removeAll()
        persistPassedDatingProfiles()
    }

    func resetDatingFilters() {
        datingSearchQuery = ""
        datingGenderFilter = .all
        datingCountryFilter = ""
        datingRequiresPhotos = false
        datingMinAge = DatingProfileCatalog.minimumAge
        datingMaxAge = DatingProfileCatalog.maximumAge
    }

    private func persistPassedDatingProfiles() {
        let ids = Array(passedDatingProfileIds).sorted()
        UserDefaults.standard.set(ids, forKey: datingPassedStorageKey)
        let uid = user.uid
        Task { [repository] in
            try? await repository.saveDatingPasses(uid: uid, passedIds: ids)
        }
    }

    /// Merges passes made on other devices with the ones remembered on this phone.
    func syncDatingPassesFromServer() async {
        guard let remote = try? await repository.fetchDatingPasses(uid: user.uid) else { return }
        let merged = passedDatingProfileIds.union(remote)
        guard merged != passedDatingProfileIds || merged.count != remote.count else { return }
        passedDatingProfileIds = merged
        persistPassedDatingProfiles()
    }

    var datingCountryFilterOptions: [String] {
        let countries = Set(
            datingProfiles
                .map { $0.country.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
        return countries.sorted()
    }

    var datingProfileCompleteness: DatingProfileCompleteness {
        DatingProfileCompletenessCalculator.evaluate(
            name: profileName,
            bio: profileBio,
            country: profileCountry,
            existingPhotoCount: existingDatingImageUrls.count,
            pendingPhotoCount: pendingDatingPhotoCount,
            hasBirthDate: profileBirthDate != nil,
            hasRelationshipGoal: profileRelationshipGoal != nil,
            interestCount: profileInterests.count,
            answeredPromptCount: profilePrompts.filter {
                !$0.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }.count
        )
    }

    func datingInviteState(for recipientId: String) -> DatingLoopInviteState {
        let sent = sentDatingLikes[recipientId] ?? .none
        if !sent.isAccepted, let received = receivedDatingLikes[recipientId], received.isAccepted {
            return received
        }
        return sent
    }

    /// Members where both sides liked each other (either invitation was accepted).
    var datingMatches: [DatingProfileRecord] {
        datingProfiles.filter { profile in
            profile.uid != user.uid
                && !blockedUserIds.contains(profile.uid)
                && datingInviteState(for: profile.uid).isAccepted
        }
    }

    func resolveDatingMatchChatId(for uid: String) async -> String? {
        blindChatIdsByPartner[uid]
    }

    private func celebrateNewDatingMatches(
        previous: [String: DatingLoopInviteState],
        current: [String: DatingLoopInviteState]
    ) {
        guard datingMatchCelebration == nil else { return }
        for (uid, state) in current {
            guard state.isAccepted,
                  previous[uid]?.isPending == true,
                  !blockedUserIds.contains(uid),
                  !celebratedMatchIds.contains(uid),
                  let profile = datingProfiles.first(where: { $0.uid == uid }) else { continue }
            celebratedMatchIds.insert(uid)
            datingMatchCelebration = DatingMatchCelebration(profile: profile, chatId: blindChatIdsByPartner[uid])
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            return
        }
    }

    /// They already liked us, so accepting makes a mutual match. Chatting happens on Blind Date.
    private func acceptMutualDatingLike(from senderId: String) async throws {
        try await repository.acceptDatingLoopLike(currentUid: user.uid, senderId: senderId)
        receivedDatingLikes[senderId] = .accepted(chatId: nil)
        Task { await refreshPartnerBlindStatuses() }
        guard celebratedMatchIds.insert(senderId).inserted else { return }
        if let profile = datingProfiles.first(where: { $0.uid == senderId }) {
            datingMatchCelebration = DatingMatchCelebration(profile: profile, chatId: blindChatIdsByPartner[senderId])
        } else {
            showDatingLoopToast("It's a match! Continue on Blind Date to chat.")
        }
        statusMessage = "It's a match."
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    /// A simultaneous swipe can leave each user with a pending outgoing and incoming like.
    /// The recipient of each record owns its acceptance, so resolve that pair once the listeners
    /// observe both sides instead of waiting for either person to tap again.
    private func resolvePendingMutualDatingLikes() {
        let candidateIds = sentDatingLikes.compactMap { recipientId, sentState in
            sentState.isPending && receivedDatingLikes[recipientId]?.isPending == true
                ? recipientId
                : nil
        }

        for recipientId in candidateIds
        where !resolvingMutualDatingLikeIds.contains(recipientId)
            && !blockedUserIds.contains(recipientId) {
            resolvingMutualDatingLikeIds.insert(recipientId)
            Task { @MainActor [weak self] in
                guard let self else { return }
                defer { self.resolvingMutualDatingLikeIds.remove(recipientId) }
                guard self.sentDatingLikes[recipientId]?.isPending == true,
                      self.receivedDatingLikes[recipientId]?.isPending == true else {
                    return
                }
                do {
                    try await self.acceptMutualDatingLike(from: recipientId)
                } catch {
                    if !self.isPermissionDenied(error) {
                        self.errorMessage = AppErrorMapper.message(from: error)
                    }
                }
            }
        }
    }

    func blindInviteState(for recipientId: String) -> BlindDateInviteState {
        sentBlindInvitations[recipientId] ?? .none
    }

    func isSendingDatingLike(to recipientId: String) -> Bool {
        sendingDatingLikeIds.contains(recipientId)
    }

    func isSendingBlindInvitation(to recipientId: String) -> Bool {
        sendingBlindInvitationIds.contains(recipientId)
    }

    func isBlockedDatingProfile(_ uid: String) -> Bool {
        blockedUserIds.contains(uid)
    }

    func showDatingLoopToast(_ message: String) {
        datingLoopToastMessage = message
        let token = UUID()
        datingLoopToastDismissToken = token
        Task {
            try? await Task.sleep(for: .seconds(3))
            guard datingLoopToastDismissToken == token else { return }
            if datingLoopToastMessage == message {
                datingLoopToastMessage = nil
            }
        }
    }

    var isObservingRealtime: Bool {
        datingProfilesListener != nil
    }

    /// The hub owns the listeners for the whole Dating Loop / Blind Date flow, so returning from
    /// a pushed screen must not tear them down and re-read every profile.
    func startRealtimeObserversIfNeeded() {
        guard !isObservingRealtime else { return }
        startRealtimeObservers()
    }

    func startRealtimeObservers() {
        stopRealtimeObservers()
        Task { await syncDatingPassesFromServer() }

        observeDatingProfiles()

        sentInvitationsListener = repository.observeSentDatingLoopInvitations(senderUid: user.uid) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let likes):
                    let previous = self.sentDatingLikes
                    self.sentDatingLikes = likes.states
                    self.sentSuperLikeDates = likes.superLikeDates
                    self.celebrateNewDatingMatches(previous: previous, current: likes.states)
                    self.resolvePendingMutualDatingLikes()
                case .failure(let error):
                    if !self.isPermissionDenied(error) {
                        self.errorMessage = AppErrorMapper.message(from: error)
                    }
                }
            }
        }

        receivedInvitationsListener = repository.observeReceivedDatingLoopInvitations(uid: user.uid) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let likes):
                    self.receivedDatingLikes = likes.states
                    self.receivedSuperLikerIds = likes.superLikerIds
                    self.resolvePendingMutualDatingLikes()
                case .failure(let error):
                    if !self.isPermissionDenied(error) {
                        self.errorMessage = AppErrorMapper.message(from: error)
                    }
                }
            }
        }

        receivedCommentsListener = repository.observeReceivedDatingComments(uid: user.uid) { [weak self] comments in
            Task { @MainActor in
                self?.receivedDatingComments = comments
            }
        }

        blindDateListeners = repository.observeBlindDateChanges(uid: user.uid) { [weak self] in
            Task { @MainActor in
                self?.scheduleBlindOverviewRefresh()
            }
        }
    }

    private func scheduleBlindOverviewRefresh() {
        blindOverviewRefreshTask?.cancel()
        blindOverviewRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self else { return }
            await self.reloadBlindDateState()
        }
    }

    func reloadBlindDateState() async {
        let overview: BlindDateOverviewRecord
        do {
            overview = try await repository.fetchBlindDateOverview(uid: user.uid)
            blindOverviewLoadError = nil
        } catch {
            if !isPermissionDenied(error) {
                blindOverviewLoadError = AppErrorMapper.message(from: error)
            }
            return
        }
        let previousStatus = blindStatus
        let wasLoaded = hasLoadedBlindOverview
        applyBlindOverview(overview)
        await refreshPartnerBlindStatuses()
        if wasLoaded, blindStatus == .active, previousStatus == .awaitingPayment || previousStatus == .matched {
            showDatingLoopToast("Payment confirmed. Your Blind Date pass is active.")
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
    }

    func refreshPartnerBlindStatuses() async {
        let ids = datingMatches.map(\.uid)
        guard !ids.isEmpty else {
            partnerBlindStatuses = [:]
            return
        }
        partnerBlindStatuses = await repository.fetchBlindDateStatuses(uids: ids)
    }

    private func observeDatingProfiles() {
        datingProfilesListener?.remove()
        datingProfilesGeneration += 1
        let generation = datingProfilesGeneration
        datingProfilesListener = repository.observeDatingProfiles(
            currentUid: user.uid,
            limit: datingProfilesLimit
        ) { [weak self] result in
            Task { @MainActor in
                guard let self, generation == self.datingProfilesGeneration else { return }
                self.hasLoadedDatingProfiles = true
                switch result {
                case .success(let payload):
                    self.datingProfiles = payload.profiles
                    self.myDatingProfile = payload.myProfile
                    self.datingProfilesHasMore = payload.hasMore
                    if let mine = payload.myProfile, !self.isProfileEditorOpen {
                        self.applyMyProfileToForm(mine)
                        self.existingBlindMediaUrls = self.mergedBlindGalleryMedia(
                            dating: mine,
                            blind: self.myBlindProfile
                        )
                    }
                    self.loadMoreDatingProfilesIfNeeded()
                case .failure(let error):
                    if self.isPermissionDenied(error) {
                        self.datingProfiles = []
                        self.myDatingProfile = nil
                    } else {
                        self.errorMessage = AppErrorMapper.message(from: error)
                    }
                }
            }
        }
    }

    /// Widens the live profile window when the swipe deck is nearly empty and older profiles exist.
    func loadMoreDatingProfilesIfNeeded() {
        guard datingProfilesHasMore,
              datingProfilesLimit < Self.datingProfilesMaxLimit,
              datingDeckProfiles.count <= 5 else { return }
        datingProfilesHasMore = false
        datingProfilesLimit = min(datingProfilesLimit + Self.datingProfilesPageSize, Self.datingProfilesMaxLimit)
        observeDatingProfiles()
    }

    func stopRealtimeObservers() {
        datingProfilesGeneration += 1
        datingProfilesListener?.remove()
        datingProfilesListener = nil
        sentInvitationsListener?.remove()
        sentInvitationsListener = nil
        receivedInvitationsListener?.remove()
        receivedInvitationsListener = nil
        receivedCommentsListener?.remove()
        receivedCommentsListener = nil
        blindDateListeners.forEach { $0.remove() }
        blindDateListeners = []
        blindOverviewRefreshTask?.cancel()
    }

    func blockDatingProfile(_ profile: DatingProfileRecord) async {
        do {
            _ = try await safetyRepository.blockUser(blocker: user, blocked: profile.asDirectoryUser())
            blockedUserIds.insert(profile.uid)
            applyBlindFilters()
            showDatingLoopToast("\(profile.displayName) has been blocked.")
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func blockBlindMember(_ profile: BlindDateProfileRecord) async {
        if let datingProfile = datingProfiles.first(where: { $0.uid == profile.userId }) {
            await blockDatingProfile(datingProfile)
            return
        }
        let directoryUser = DirectoryUserRecord(
            id: profile.userId,
            uid: profile.userId,
            name: profile.displayName,
            email: "",
            username: "",
            phoneNumber: "",
            profileImageUrl: profile.normalizedMediaURLs.first
        )
        do {
            _ = try await safetyRepository.blockUser(blocker: user, blocked: directoryUser)
            blockedUserIds.insert(profile.userId)
            applyBlindFilters()
            showDatingLoopToast("\(profile.displayName) has been blocked.")
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    /// Returns true when the report was filed, so the caller can close the sheet.
    func reportMember(
        uid: String,
        name: String,
        reason: DatingReportReason,
        details: String,
        source: DatingReportSource
    ) async -> Bool {
        do {
            try await safetyRepository.reportUser(
                reporterUid: user.uid,
                reporterName: myDatingProfile?.displayName ?? user.email ?? "",
                reportedUid: uid,
                reportedName: name,
                reason: reason.rawValue,
                details: details,
                eventName: source.eventName,
                source: source.rawValue
            )
            showDatingLoopToast("Thanks. Our team will review your report.")
            return true
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return false
        }
    }

    func refreshBlockedUsers() async {
        do {
            blockedUserIds = try await safetyRepository.fetchBlockedUserIds(uid: user.uid)
            applyBlindFilters()
        } catch {
            if !isPermissionDenied(error) {
                errorMessage = AppErrorMapper.message(from: error)
            }
        }
    }

    func gateDatingLoopFlow() -> DateGateResult {
        if !canAccessDating {
            return .accessDenied
        }
        if !hasVerifiedAge {
            return .requireAge
        }
        return .proceed
    }

    func gateBlindDateFlow() -> DateGateResult {
        if !canAccessDating {
            return .accessDenied
        }
        if !hasVerifiedAge {
            return .requireAge
        }
        if !hasDatingPreferences {
            return .requirePreferences
        }
        return .proceed
    }

    func verifyAge(_ age: Int) {
        selectedAge = age
        hasVerifiedAge = age >= 18 && canAccessDating
        if hasVerifiedAge {
            UserDefaults.standard.set(true, forKey: ageVerificationStorageKey)
        } else {
            UserDefaults.standard.removeObject(forKey: ageVerificationStorageKey)
        }
    }

    func restoreAgeVerificationIfNeeded() {
        guard canAccessDating else {
            hasVerifiedAge = false
            return
        }
        if UserDefaults.standard.bool(forKey: ageVerificationStorageKey) {
            hasVerifiedAge = true
        }
    }

    func clearAgeVerificationStorage() {
        UserDefaults.standard.removeObject(forKey: ageVerificationStorageKey)
    }

    func updateDatingSearchQuery(_ value: String) {
        datingSearchQuery = value
    }

    func updateDatingGenderFilter(_ value: BlindGenderFilter) {
        datingGenderFilter = value
    }

    func updateDatingCountryFilter(_ value: String) {
        datingCountryFilter = value
    }

    func updateDatingRequiresPhotos(_ value: Bool) {
        datingRequiresPhotos = value
    }

    func removeExistingDatingPhoto(at index: Int) {
        guard existingDatingImageUrls.indices.contains(index) else { return }
        existingDatingImageUrls.remove(at: index)
    }

    func moveExistingDatingPhoto(from source: IndexSet, to destination: Int) {
        existingDatingImageUrls.move(fromOffsets: source, toOffset: destination)
    }

    func removeExistingBlindMedia(at index: Int) {
        guard existingBlindMediaUrls.indices.contains(index) else { return }
        existingBlindMediaUrls.remove(at: index)
    }

    func moveExistingBlindMedia(from source: IndexSet, to destination: Int) {
        existingBlindMediaUrls.move(fromOffsets: source, toOffset: destination)
    }

    func saveBlindDateProfile(newMedia: [DateMediaUpload]) async {
        guard canAccessDating else {
            errorMessage = datingAccessDeniedMessage
            return
        }
        guard blindStatus == .active || blindStatus == .matched || hasBlindProfile else {
            errorMessage = "Join Blind Date before editing your profile."
            return
        }

        let cleanName = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBio = profileBio.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanBio.isEmpty else {
            errorMessage = "Add a short bio before saving."
            return
        }
        guard !existingBlindMediaUrls.isEmpty || !newMedia.isEmpty else {
            errorMessage = "Add at least one photo or video before saving."
            return
        }

        isLoading = true
        errorMessage = nil
        statusMessage = nil
        blindProfileSaveUploadProgress = newMedia.isEmpty ? nil : (0, newMedia.count)
        defer {
            isLoading = false
            blindProfileSaveUploadProgress = nil
        }

        do {
            let datingPhotoUrls = existingBlindMediaUrls
                .filter { !Self.isVideoMediaURL($0) }
                .prefix(Self.datingLoopMaxPhotoCount)

            try await repository.saveDatingProfile(
                uid: user.uid,
                name: cleanName,
                bio: cleanBio,
                gender: profileGender,
                lookingFor: profileLookingFor,
                phone: profilePhone,
                country: CountryDirectory.canonicalGlobalCountry(from: profileCountry) ?? profileCountry.trimmingCharacters(in: .whitespacesAndNewlines),
                existingImageUrls: Array(datingPhotoUrls),
                newImageData: []
            )

            try await repository.updateBlindDateProfile(
                uid: user.uid,
                name: cleanName,
                bio: cleanBio,
                gender: profileGender,
                lookingFor: profileLookingFor,
                existingMediaUrls: existingBlindMediaUrls,
                newMedia: newMedia
            ) { completed, total in
                Task { @MainActor in
                    self.blindProfileSaveUploadProgress = (completed, total)
                }
            }

            statusMessage = "Dating and Blind Date profiles updated."
            let (profiles, mine) = try await repository.fetchDatingProfiles(currentUid: user.uid, limit: datingProfilesLimit)
            datingProfiles = profiles
            myDatingProfile = mine
            if let mine {
                applyMyProfileToForm(mine)
            }
            applyBlindOverview(try await repository.fetchBlindDateOverview(uid: user.uid))
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func saveDatingPreferences(gender: DatingGender, lookingFor: DatingLookingFor) {
        profileGender = gender
        profileLookingFor = lookingFor
    }

    func refresh() async {
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            let accessFlags = try await repository.fetchDatingAccessFlags(uid: user.uid)
            canAccessDating = accessFlags.canAccessDating
            isBlindDateEnabled = accessFlags.isBlindDateEnabled
            accountBirthDate = accessFlags.accountBirthDate
            if let accountBirthDate = accessFlags.accountBirthDate {
                profileBirthDate = accountBirthDate
            }
            if !canAccessDating {
                hasVerifiedAge = false
                clearAgeVerificationStorage()
            } else {
                restoreAgeVerificationIfNeeded()
            }

            await refreshBlockedUsers()

            let overview = try await repository.fetchBlindDateOverview(uid: user.uid)
            blindOverviewLoadError = nil
            applyBlindOverview(overview)
            await refreshPartnerBlindStatuses()

            do {
                let preview = try await repository.fetchBlindDatePaymentPreview(uid: user.uid)
                blindDateFeeUsd = preview.feeUsd
                applyBlindDatePaymentPreview(preview)
                hasBlindPaymentPreview = true
            } catch {
                // Keep defaults when payment preview docs are restricted.
                hasBlindPaymentPreview = false
                clearBlindDatePaymentPreview()
            }
        } catch {
            if isPermissionDenied(error) {
                errorMessage = nil
                statusMessage = "Date Hub data is currently restricted for this account by backend rules."
                datingProfiles = []
                myDatingProfile = nil
                blindProfiles = []
                filteredBlindProfiles = []
                receivedInvitations = []
                sentInvitations = []
                invitationTimeline = []
                matchedChatId = nil
                blindFormerPartnerId = nil
                blindMatchReleasedAt = nil
                sentDatingLikes = [:]
                receivedDatingLikes = [:]
                sentBlindInvitations = [:]
            } else {
                let message = AppErrorMapper.message(from: error)
                errorMessage = message
                if !hasLoadedBlindOverview {
                    blindOverviewLoadError = message
                }
            }
        }
    }

    func retryBlindOverview() async {
        blindOverviewLoadError = nil
        await reloadBlindDateState()
        if !hasBlindPaymentPreview {
            await refreshBlindDatePaymentPreview()
        }
    }

    func saveDatingProfile(newImageData: [Data]) async {
        guard canAccessDating else {
            errorMessage = datingAccessDeniedMessage
            return
        }
        guard let birthDate = profileBirthDate else {
            errorMessage = "Add your birthday. Only your age is shown on your profile."
            return
        }
        let age = DatingProfileCatalog.age(from: birthDate)
        guard age >= DatingProfileCatalog.minimumAge else {
            errorMessage = "You must be 18 or older to use Dating Loop."
            return
        }
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        profileSaveUploadProgress = newImageData.isEmpty ? nil : (0, newImageData.count)
        defer {
            isLoading = false
            profileSaveUploadProgress = nil
        }

        do {
            try await repository.saveDatingProfile(
                uid: user.uid,
                name: profileName,
                bio: profileBio,
                gender: profileGender,
                lookingFor: profileLookingFor,
                phone: profilePhone,
                country: CountryDirectory.canonicalGlobalCountry(from: profileCountry) ?? profileCountry.trimmingCharacters(in: .whitespacesAndNewlines),
                existingImageUrls: existingDatingImageUrls,
                newImageData: newImageData,
                extras: DatingProfileExtras(
                    birthDate: birthDate,
                    relationshipGoal: profileRelationshipGoal?.rawValue ?? "",
                    interests: profileInterests,
                    prompts: profilePrompts.filter {
                        !$0.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    },
                    jobTitle: profileJobTitle,
                    school: profileSchool
                )
            ) { completed, total in
                Task { @MainActor in
                    self.profileSaveUploadProgress = (completed, total)
                }
            }
            statusMessage = "Dating profile saved."
            verifyAge(age)
            pendingDatingPhotoCount = 0
            let (profiles, mine) = try await repository.fetchDatingProfiles(currentUid: user.uid, limit: datingProfilesLimit)
            datingProfiles = profiles
            myDatingProfile = mine
            applyMyProfileToForm(mine)
            applyBlindFilters()

            if blindStatus == .active || blindStatus == .matched || hasBlindProfile {
                try await repository.updateBlindDateProfile(
                    uid: user.uid,
                    name: profileName,
                    bio: profileBio,
                    gender: profileGender,
                    lookingFor: profileLookingFor,
                    existingMediaUrls: existingBlindMediaUrls,
                    newMedia: []
                )
                applyBlindOverview(try await repository.fetchBlindDateOverview(uid: user.uid))
            }
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    private func applyBlindDatePaymentPreview(_ preview: BlindDatePaymentPreviewRecord) {
        hasBlindCardFundingSource = preview.hasReadyCardFundingMethod
        blindDateCardFundingSourceLabel = preview.cardFundingMethodLabel
        hasBlindMobileMoneyFundingSource = preview.hasReadyMobileMoneyFundingMethod
        blindDateMobileMoneyFundingSourceLabel = preview.mobileMoneyFundingMethodLabel
        blindMobileMoneyPaymentMethodId = preview.mobileMoneyPaymentMethodId
        blindMobileMoneyLocalEstimate = preview.mobileMoneyLocalEstimate
    }

    private func clearBlindDatePaymentPreview() {
        hasBlindCardFundingSource = false
        blindDateCardFundingSourceLabel = "Card · secure Stripe checkout"
        hasBlindMobileMoneyFundingSource = false
        blindDateMobileMoneyFundingSourceLabel = "Add verified mobile money in Wallet > Payment Methods"
        blindMobileMoneyPaymentMethodId = nil
        blindMobileMoneyLocalEstimate = nil
    }

    func refreshBlindDatePaymentPreview() async {
        if let preview = try? await repository.fetchBlindDatePaymentPreview(uid: user.uid) {
            blindDateFeeUsd = preview.feeUsd
            applyBlindDatePaymentPreview(preview)
            hasBlindPaymentPreview = true
        } else {
            hasBlindPaymentPreview = false
            clearBlindDatePaymentPreview()
        }
    }

    func deleteDatingProfile() async {
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            try await repository.deleteDatingProfile(uid: user.uid)
            myDatingProfile = nil
            myBlindProfile = nil
            clearAgeVerificationStorage()
            hasVerifiedAge = false
            profileName = ""
            profileBio = ""
            profilePhone = ""
            existingDatingImageUrls = []
            profileBirthDate = accountBirthDate
            profileRelationshipGoal = nil
            profileInterests = []
            profilePrompts = []
            profileJobTitle = ""
            profileSchool = ""
            statusMessage = "Dating profile deleted. Blind Date is hidden from discovery."
            let (profiles, _) = try await repository.fetchDatingProfiles(currentUid: user.uid, limit: datingProfilesLimit)
            datingProfiles = profiles
            await reloadBlindDateState()
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    /// Leaves Blind Date discovery. Pass stays inactive until join/rejoin with an eligible Dating Loop profile.
    func leaveBlindDate() async {
        guard !isProcessingBlindPayment else { return }
        isProcessingBlindPayment = true
        errorMessage = nil
        statusMessage = nil
        defer { isProcessingBlindPayment = false }
        do {
            try await repository.leaveBlindDate()
            statusMessage = "Profile hidden. You left Blind Date discovery."
            await reloadBlindDateState()
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    /// One pass covers one match: first-timers join, matched members rejoin.
    func payForBlindDate(using fundingPreference: BlindDateFundingPreference) async {
        if blindStatus == .matched {
            await rejoinBlindDate(fundingPreference: fundingPreference)
        } else {
            await joinBlindDate(newMediaData: [], fundingPreference: fundingPreference)
        }
    }

    func joinBlindDate(
        newMediaData: [DateMediaUpload],
        fundingPreference: BlindDateFundingPreference = .stripeCard
    ) async {
        guard canAccessDating else {
            errorMessage = datingAccessDeniedMessage
            return
        }
        guard isBlindDateEnabled else {
            errorMessage = "Blind Date is temporarily unavailable."
            return
        }
        let mediaUrls = existingBlindMediaUrls.isEmpty
            ? mergedBlindGalleryMedia(dating: myDatingProfile, blind: myBlindProfile)
            : existingBlindMediaUrls
        guard !mediaUrls.isEmpty || !newMediaData.isEmpty else {
            errorMessage = "Add at least one photo to your dating profile first."
            return
        }
        guard !profileBio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Add a short bio to your dating profile first."
            return
        }
        guard !isProcessingBlindPayment else { return }
        isProcessingBlindPayment = true
        errorMessage = nil
        statusMessage = nil
        defer { isProcessingBlindPayment = false }

        do {
            let result = try await repository.joinBlindDate(
                uid: user.uid,
                existingMediaUrls: mediaUrls,
                mediaData: newMediaData,
                bio: profileBio,
                gender: profileGender,
                lookingFor: profileLookingFor,
                fundingPreference: fundingPreference,
                mobileMoneyPaymentMethodId: blindMobileMoneyPaymentMethodId
            )
            handleBlindCheckoutResult(result)
            await reloadBlindDateState()
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func rejoinBlindDate(fundingPreference: BlindDateFundingPreference = .stripeCard) async {
        guard canAccessDating else {
            errorMessage = datingAccessDeniedMessage
            return
        }
        guard isBlindDateEnabled else {
            errorMessage = "Blind Date is temporarily unavailable."
            return
        }
        guard !isProcessingBlindPayment else { return }
        isProcessingBlindPayment = true
        errorMessage = nil
        statusMessage = nil
        defer { isProcessingBlindPayment = false }

        do {
            let result = try await repository.rejoinBlindDate(
                fundingPreference: fundingPreference,
                mobileMoneyPaymentMethodId: blindMobileMoneyPaymentMethodId
            )
            handleBlindCheckoutResult(result)
            await reloadBlindDateState()
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    private func handleBlindCheckoutResult(_ result: BlindDateCheckoutResult) {
        if let url = result.checkoutUrl {
            blindCheckoutURL = url
        } else if result.mobileMoneyOrderId != nil && result.awaitingPayment {
            showDatingLoopToast("Approve the payment prompt on your phone to unlock Blind Date.")
        } else if !result.awaitingPayment {
            showDatingLoopToast("Your Blind Date pass is active.")
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        statusMessage = result.message
    }

    /// Opens the chat if it exists, accepts their Blind Date invite, or invites them.
    /// Returns a chat id when one is ready.
    func startBlindDateChat(with uid: String) async -> String? {
        guard !startingBlindChatIds.contains(uid) else { return nil }
        startingBlindChatIds.insert(uid)
        defer { startingBlindChatIds.remove(uid) }

        switch blindPairStage(for: uid) {
        case .chatReady(let chatId):
            return chatId
        case .partnerInvitedYou:
            do {
                let chatId = try await repository.acceptBlindDateInvitation(senderId: uid)
                matchedChatId = chatId
                blindChatIdsByPartner[uid] = chatId
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                await reloadBlindDateState()
                return chatId
            } catch {
                errorMessage = AppErrorMapper.message(from: error)
            }
        case .readyToStart:
            if datingInviteState(for: uid).isAccepted {
                do {
                    if let chatId = try await repository.startBlindDateMatchChat(partnerId: uid) {
                        matchedChatId = chatId
                        blindChatIdsByPartner[uid] = chatId
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        await reloadBlindDateState()
                        return chatId
                    }
                } catch {
                    errorMessage = AppErrorMapper.message(from: error)
                    await reloadBlindDateState()
                    return nil
                }
            }
            await sendBlindInvitation(to: uid)
            if blindInviteState(for: uid) == .pending {
                let name = datingProfiles.first(where: { $0.uid == uid })?.displayName ?? "your match"
                showDatingLoopToast("Chat request sent. \(name) opens it from Blind Date.")
            }
        case .invitedPartner, .waitingForPartnerPass, .myPaymentProcessing, .needsMyPass:
            break
        }
        return nil
    }

    @discardableResult
    func sendDatingComment(to recipientId: String, text: String) async -> Bool {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else { return false }
        guard let mine = myDatingProfile else {
            errorMessage = "Create your dating profile before commenting."
            return false
        }
        guard !sendingDatingCommentIds.contains(recipientId) else { return false }
        sendingDatingCommentIds.insert(recipientId)
        defer { sendingDatingCommentIds.remove(recipientId) }

        do {
            try await repository.sendDatingComment(
                currentUid: user.uid,
                recipientId: recipientId,
                text: cleanText,
                senderName: mine.displayName,
                senderPhotoUrl: mine.normalizedImageURLs.first ?? ""
            )
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return false
        }
        let name = datingProfiles.first(where: { $0.uid == recipientId })?.displayName ?? "They"
        showDatingLoopToast("Comment sent to \(name).")
        return true
    }

    /// Replying to a comment means liking them back; the conversation itself happens on Blind Date.
    func replyToDatingComment(_ comment: DatingCommentRecord) async {
        guard !datingInviteState(for: comment.senderId).isAccepted else { return }
        await sendDatingLike(to: comment.senderId)
    }

    func dismissDatingComment(_ comment: DatingCommentRecord) async {
        do {
            try await repository.deleteDatingComment(ownerUid: user.uid, senderId: comment.senderId)
            receivedDatingComments.removeAll { $0.senderId == comment.senderId }
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func sendBlindInvitation(to recipientId: String) async {
        guard canAccessDating else {
            errorMessage = datingAccessDeniedMessage
            return
        }
        guard canSendBlindDateInvitations else {
            errorMessage = blindMatchHoldStatusMessage
            return
        }
        guard !sendingBlindInvitationIds.contains(recipientId) else { return }
        guard blindInviteState(for: recipientId).isActionEnabled else { return }

        sendingBlindInvitationIds.insert(recipientId)
        defer { sendingBlindInvitationIds.remove(recipientId) }

        do {
            try await repository.sendBlindDateInvitation(currentUid: user.uid, recipientId: recipientId)
            sentBlindInvitations[recipientId] = .pending
            statusMessage = "Invitation sent. Waiting for response."
            applyBlindOverview(try await repository.fetchBlindDateOverview(uid: user.uid))
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    @discardableResult
    func sendDatingLike(to recipientId: String, superLike: Bool = false) async -> Bool {
        if superLike && superLikesRemainingToday == 0 {
            errorMessage = "You've used today's Super Like. You'll get a new one tomorrow."
            return false
        }
        guard canAccessDating else {
            errorMessage = datingAccessDeniedMessage
            return false
        }
        guard hasDatingProfile else {
            errorMessage = "Create your Dating Loop profile before liking someone."
            return false
        }
        guard !sendingDatingLikeIds.contains(recipientId) else { return false }
        guard datingInviteState(for: recipientId).isActionEnabled else { return false }

        sendingDatingLikeIds.insert(recipientId)
        defer { sendingDatingLikeIds.remove(recipientId) }
        // Reserve today's Super Like before the network call so two quick swipes can't both use it.
        let previousSuperLikeDate = sentSuperLikeDates[recipientId]
        if superLike {
            sentSuperLikeDates[recipientId] = Date()
        }
        func releaseSuperLikeReservation() {
            guard superLike else { return }
            sentSuperLikeDates[recipientId] = previousSuperLikeDate
        }

        do {
            if let theirLike = try? await repository.fetchReceivedDatingLoopInvitation(
                recipientUid: user.uid,
                senderId: recipientId
            ), theirLike.isPending {
                releaseSuperLikeReservation()
                try await acceptMutualDatingLike(from: recipientId)
                return true
            }
            let result = try await repository.sendDatingLike(
                currentUid: user.uid,
                recipientId: recipientId,
                superLike: superLike
            )
            let likedName = datingProfiles.first(where: { $0.uid == recipientId })?.displayName ?? "this member"
            statusMessage = nil

            switch result {
            case .created:
                sentDatingLikes[recipientId] = .pending
                showDatingLoopToast(
                    superLike
                        ? "You Super Liked \(likedName). They'll see you stood out."
                        : "You liked \(likedName). If they like you back, it's a match."
                )
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            case .alreadyExists(let state):
                releaseSuperLikeReservation()
                sentDatingLikes[recipientId] = state
                showDatingLoopToast(
                    state.isAccepted
                        ? "You already matched with \(likedName)."
                        : "You already liked \(likedName)."
                )
            }
            return true
        } catch {
            releaseSuperLikeReservation()
            let message = AppErrorMapper.message(from: error)
            if message == "A chat request with this member is already pending." {
                showDatingLoopToast(message)
            } else {
                errorMessage = message
            }
            return false
        }
    }

    func declineBlindInvitation(_ invitation: BlindDateInvitationRecord) async {
        do {
            try await repository.declineBlindDateInvitation(senderId: invitation.senderId)
            statusMessage = "Invitation declined."
            applyBlindOverview(try await repository.fetchBlindDateOverview(uid: user.uid))
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func updateBlindSearchQuery(_ value: String) {
        blindSearchQuery = value
        applyBlindFilters()
    }

    func updateBlindGenderFilter(_ value: BlindGenderFilter) {
        blindGenderFilter = value
        applyBlindFilters()
    }

    private func applyMyProfileToForm(_ profile: DatingProfileRecord?) {
        guard let profile else {
            return
        }
        profileName = profile.name
        profileBio = profile.bio
        profilePhone = profile.phone
        if let canonicalCountry = CountryDirectory.canonicalGlobalCountry(from: profile.country) {
            profileCountry = canonicalCountry
        } else if !profile.country.isEmpty {
            profileCountry = profile.country
        }
        existingDatingImageUrls = profile.imageUrls
        profileGender = DatingGender(rawValue: profile.gender.uppercased()) ?? .other
        profileLookingFor = DatingLookingFor(rawValue: profile.lookingFor.uppercased()) ?? .everyone
        profileBirthDate = accountBirthDate ?? profile.privateBirthDate
        profileRelationshipGoal = profile.goal
        profileInterests = profile.interests
        profilePrompts = profile.prompts
        profileJobTitle = profile.jobTitle
        profileSchool = profile.school
        refreshPublicAgeIfNeeded(profile)
    }

    private func refreshPublicAgeIfNeeded(_ profile: DatingProfileRecord) {
        guard let birthDate = profile.privateBirthDate else { return }
        let currentAge = DatingProfileCatalog.age(from: birthDate)
        guard currentAge >= DatingProfileCatalog.minimumAge, profile.age != currentAge else { return }
        let uid = user.uid
        Task { [repository] in
            try? await repository.updatePublicDatingAge(uid: uid, age: currentAge)
        }
    }

    func toggleDatingInterest(_ interest: String) {
        if let index = profileInterests.firstIndex(of: interest) {
            profileInterests.remove(at: index)
        } else if profileInterests.count < DatingProfileCatalog.maxInterests {
            profileInterests.append(interest)
        }
    }

    func addDatingPrompt(question: String) {
        guard profilePrompts.count < DatingProfileCatalog.maxPrompts,
              !profilePrompts.contains(where: { $0.question == question }) else { return }
        profilePrompts.append(DatingPrompt(question: question, answer: ""))
    }

    func removeDatingPrompt(question: String) {
        profilePrompts.removeAll { $0.question == question }
    }

    private func mergedBlindGalleryMedia(
        dating: DatingProfileRecord?,
        blind: BlindDateProfileRecord?
    ) -> [String] {
        var merged: [String] = []
        func appendUnique(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !merged.contains(trimmed) else { return }
            merged.append(trimmed)
        }
        for url in dating?.imageUrls ?? [] {
            appendUnique(url)
        }
        for url in blind?.normalizedMediaURLs ?? [] {
            appendUnique(url)
        }
        return merged
    }

    private func applyMyBlindProfileToForm(_ profile: BlindDateProfileRecord?) {
        myBlindProfile = profile
        if let mine = myDatingProfile {
            applyMyProfileToForm(mine)
        } else if let profile {
            profileName = profile.displayName == "Member" ? "" : profile.displayName
            profileBio = profile.bio
            profileGender = DatingGender(rawValue: profile.gender.uppercased()) ?? .other
        }
        existingBlindMediaUrls = mergedBlindGalleryMedia(dating: myDatingProfile, blind: profile)
    }

    private func applyBlindOverview(_ overview: BlindDateOverviewRecord) {
        hasLoadedBlindOverview = true
        blindStatus = overview.status
        isStaffExempt = overview.isStaffExempt
        matchedChatId = overview.matchedChatId
        blindChatIdsByPartner = overview.chatIdsByPartner
        blindMatchedPartnerId = overview.matchedPartnerId
        blindPaymentDetail = overview.paymentDetail
        isBlindMobileMoneyPaymentPending = overview.isMobileMoneyPaymentPending
        blindFormerPartnerId = overview.formerMatchedPartnerId
        blindMatchReleasedAt = overview.matchReleasedAt
        applyMyBlindProfileToForm(overview.myProfile)
        blindProfiles = overview.profiles
        receivedInvitations = overview.receivedInvitations
        sentInvitations = overview.sentInvitations
        invitationTimeline = overview.invitationTimeline
        sentBlindInvitations = Dictionary(
            uniqueKeysWithValues: overview.sentInvitations.map { invite in
                let normalized = invite.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let state: BlindDateInviteState
                switch normalized {
                case "accepted", "matched":
                    state = .accepted
                case "pending":
                    state = .pending
                default:
                    state = .none
                }
                return (invite.recipientId, state)
            }
        )
        applyBlindFilters()
    }

    private func applyBlindFilters() {
        let query = blindSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let genderRaw = blindGenderFilter.targetRawValue
        // Accepting checks both stored Blind Date profiles, so filter on those to avoid invites that can't connect.
        let viewerGender = myBlindProfile.flatMap { DatingGender(rawValue: $0.gender.uppercased()) } ?? profileGender
        let viewerLookingFor = myBlindProfile.flatMap { DatingLookingFor(rawValue: $0.lookingFor.uppercased()) } ?? profileLookingFor

        filteredBlindProfiles = blindProfiles.filter { profile in
            guard profile.userId != user.uid, !blockedUserIds.contains(profile.userId) else { return false }
            let matchesQuery = query.isEmpty || profile.name.lowercased().contains(query)
            let matchesGender = genderRaw == nil || profile.gender.uppercased() == genderRaw
            let matchesPreference = DatingPreferenceMatcher.isDatingLoopCompatible(
                viewerGender: viewerGender,
                viewerLookingFor: viewerLookingFor,
                profileGender: profile.gender,
                profileLookingFor: profile.lookingFor
            )
            return matchesQuery && matchesGender && matchesPreference
        }
    }

    private func isPermissionDenied(_ error: Error) -> Bool {
        let message = (error as NSError).localizedDescription.lowercased()
        return message.contains("permission_denied")
            || message.contains("insufficient permissions")
            || message.contains("missing or insufficient permissions")
    }
}

struct DatingMatchCelebration: Identifiable {
    let id = UUID()
    let profile: DatingProfileRecord
    let chatId: String?
}
