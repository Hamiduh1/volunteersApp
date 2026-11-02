import Foundation
import FirebaseAuth
import FirebaseAppCheck
import FirebaseFirestore
import FirebaseFunctions
import FirebaseStorage

struct BlindDateOverviewRecord {
    let status: BlindDateUserStatusRecord
    let isStaffExempt: Bool
    let matchedChatId: String?
    let formerMatchedPartnerId: String?
    let matchReleasedAt: Date?
    let myProfile: BlindDateProfileRecord?
    let profiles: [BlindDateProfileRecord]
    let receivedInvitations: [BlindDateInvitationRecord]
    let sentInvitations: [BlindDateInvitationRecord]
    let invitationTimeline: [BlindDateTimelineItemRecord]
    /// Partner uid -> chat id for every accepted Blind Date invitation, sent or received.
    let chatIdsByPartner: [String: String]
    let matchedPartnerId: String?
    let paymentDetail: String?
    let isMobileMoneyPaymentPending: Bool
}

struct DatingCommentRecord: Identifiable, Equatable {
    let senderId: String
    let senderName: String
    let senderPhotoUrl: String
    let text: String
    let createdAt: Date?

    var id: String { senderId }
}

struct BlindDatePaymentPreviewRecord {
    let feeUsd: Double
    let hasReadyCardFundingMethod: Bool
    let cardFundingMethodLabel: String
    let hasReadyMobileMoneyFundingMethod: Bool
    let mobileMoneyFundingMethodLabel: String
    var mobileMoneyPaymentMethodId: String? = nil
    /// e.g. "≈ GHS 152.40", from live provider pricing.
    var mobileMoneyLocalEstimate: String? = nil

    var hasReadyFundingMethod: Bool {
        hasReadyCardFundingMethod || hasReadyMobileMoneyFundingMethod
    }
}

enum BlindDateFundingPreference: String {
    case stripeCard = "STRIPE_CARD"
    case afriexMobileMoney = "AFRIEX_MOBILE_MONEY"

    var buttonTitle: String {
        switch self {
        case .stripeCard:
            return "Pay by card"
        case .afriexMobileMoney:
            return "Pay by mobile money"
        }
    }

    var paymentRail: String {
        switch self {
        case .stripeCard:
            return "STRIPE"
        case .afriexMobileMoney:
            return "MOBILE_MONEY"
        }
    }
}

struct BlindDateCheckoutResult {
    let charged: Bool
    let awaitingPayment: Bool
    let message: String
    var checkoutUrl: URL? = nil
    var mobileMoneyOrderId: String? = nil
}

struct DateMediaUpload {
    let data: Data
    let fileExtension: String
    let contentType: String
}

struct DatingProfilesPayload {
    let profiles: [DatingProfileRecord]
    let myProfile: DatingProfileRecord?
    /// The query hit its limit, so older profiles exist beyond this page.
    let hasMore: Bool
}

struct DatingProfileExtras {
    var birthDate: Date?
    var relationshipGoal: String
    var interests: [String]
    var prompts: [DatingPrompt]
    var jobTitle: String
    var school: String
}

struct SentDatingLoopLikes {
    var states: [String: DatingLoopInviteState]
    var superLikeDates: [String: Date]
}

struct ReceivedDatingLoopLikes {
    var states: [String: DatingLoopInviteState]
    var superLikerIds: Set<String>
}

private final class LatestSnapshotGate: @unchecked Sendable {
    private let lock = NSLock()
    private var issued = 0
    private var delivered = 0

    func issue() -> Int {
        lock.lock()
        defer { lock.unlock() }
        issued += 1
        return issued
    }

    func claim(_ ticket: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard ticket > delivered else { return false }
        delivered = ticket
        return true
    }
}

enum DatingLikeWriteResult {
    case created
    case alreadyExists(DatingLoopInviteState)
}

final class DateRepository {
    private static let blindDateMatchHoldInterval: TimeInterval = 3 * 24 * 60 * 60

    private let db = Firestore.firestore()
    private let storage = Storage.storage()
    private let safetyRepository = UserSafetyRepository()
    private let datingPrivateContactDocId = "contact"

    func fetchDatingProfiles(
        currentUid: String?,
        limit: Int = 200
    ) async throws -> ([DatingProfileRecord], DatingProfileRecord?) {
        let snapshot: QuerySnapshot
        do {
            snapshot = try await db.collection(FirestoreCollection.datingProfiles.rawValue)
                .order(by: "createdAt", descending: true)
                .limit(to: limit)
                .getDocuments()
        } catch {
            if isPermissionDenied(error) {
                return ([], nil)
            }
            throw error
        }

        let payload = try await resolveDatingProfiles(from: snapshot.documents, currentUid: currentUid, limit: limit)
        return (payload.profiles, payload.myProfile)
    }

    func observeDatingProfiles(
        currentUid: String?,
        limit: Int = 200,
        onChange: @escaping (Result<DatingProfilesPayload, Error>) -> Void
    ) -> ListenerRegistration {
        let gate = LatestSnapshotGate()
        return db.collection(FirestoreCollection.datingProfiles.rawValue)
            .order(by: "createdAt", descending: true)
            .limit(to: limit)
            .addSnapshotListener { snapshot, error in
                let ticket = gate.issue()
                if let error {
                    if gate.claim(ticket) { onChange(.failure(error)) }
                    return
                }
                guard let snapshot else { return }
                Task {
                    do {
                        let payload = try await self.resolveDatingProfiles(
                            from: snapshot.documents,
                            currentUid: currentUid,
                            limit: limit
                        )
                        // Each snapshot resolves asynchronously; never let an older one overwrite a newer one.
                        if gate.claim(ticket) { onChange(.success(payload)) }
                    } catch {
                        if gate.claim(ticket) { onChange(.failure(error)) }
                    }
                }
            }
    }

    private func resolveDatingProfiles(
        from documents: [QueryDocumentSnapshot],
        currentUid: String?,
        limit: Int
    ) async throws -> DatingProfilesPayload {
        let rawProfiles = documents.compactMap(parseDatingProfile)
        let activeIds: Set<String>
        do {
            activeIds = try await filterActiveRegisteredUserIds(userIds: rawProfiles.map(\.uid))
        } catch {
            if isPermissionDenied(error) {
                activeIds = Set(rawProfiles.map(\.uid))
            } else {
                throw error
            }
        }
        let profiles = rawProfiles.filter { activeIds.contains($0.uid) }
        var myProfile: DatingProfileRecord?
        if let uid = currentUid?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty {
            var base = profiles.first(where: { $0.uid == uid })
            if base == nil,
               let doc = try? await db.collection(FirestoreCollection.datingProfiles.rawValue)
                .document(uid)
                .getDocument() {
                base = parseDatingProfile(doc)
            }
            if let base {
                let details = try await fetchDatingPrivateDetails(uid: uid)
                myProfile = base.withPrivateDetails(phone: details.phone, birthDate: details.birthDate)
            }
        }
        return DatingProfilesPayload(
            profiles: profiles,
            myProfile: myProfile,
            hasMore: documents.count >= limit
        )
    }

    func saveDatingProfile(
        uid: String,
        name: String,
        bio: String,
        gender: DatingGender,
        lookingFor: DatingLookingFor,
        phone: String,
        country: String,
        existingImageUrls: [String],
        newImageData: [Data],
        extras: DatingProfileExtras? = nil,
        onUploadProgress: ((Int, Int) -> Void)? = nil
    ) async throws {
        try assertSessionUid(uid)
        try await ensureAppCheckTokenReady()

        var uploadedUrls = existingImageUrls
        let uploadTotal = newImageData.count
        for (index, data) in newImageData.enumerated() {
            let path = "\(StorageFolder.datingImages.rawValue)/\(uid)/\(UUID().uuidString).jpg"
            let url = try await uploadImage(data: data, path: path)
            uploadedUrls.append(url)
            onUploadProgress?(index + 1, uploadTotal)
        }

        let profileRef = db.collection(FirestoreCollection.datingProfiles.rawValue).document(uid)
        var payload: [String: Any] = [
            "uid": uid,
            "name": name.trimmingCharacters(in: .whitespacesAndNewlines),
            "bio": bio.trimmingCharacters(in: .whitespacesAndNewlines),
            "gender": gender.rawValue,
            "lookingFor": lookingFor.rawValue,
            "country": country.trimmingCharacters(in: .whitespacesAndNewlines),
            "imageUrls": uploadedUrls,
            "updatedAt": FieldValue.serverTimestamp(),
            "phone": FieldValue.delete()
        ]
        if let extras {
            payload["relationshipGoal"] = extras.relationshipGoal
            payload["interests"] = Array(extras.interests.prefix(DatingProfileCatalog.maxInterests))
            payload["prompts"] = extras.prompts.prefix(DatingProfileCatalog.maxPrompts).map {
                ["question": $0.question, "answer": $0.answer.trimmingCharacters(in: .whitespacesAndNewlines)]
            }
            payload["jobTitle"] = extras.jobTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            payload["school"] = extras.school.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // The server re-derives the public age from the account birthdate; match it so saves don't flip it.
        if let birthDate = await fetchAccountBirthDate(uid: uid) ?? extras?.birthDate {
            payload["age"] = DatingProfileCatalog.age(from: birthDate)
        }
        // Feeds sort by createdAt, so editing a profile must not move it back to the top.
        let existing = try? await profileRef.getDocument()
        if existing?.get("createdAt") as? Timestamp == nil {
            payload["createdAt"] = FieldValue.serverTimestamp()
        }

        try await profileRef.setData(payload, merge: true)

        try await saveDatingPrivateDetails(uid: uid, phone: phone, birthDate: extras?.birthDate)
    }

    /// Keeps the public age in step with the private birthdate (ages change on birthdays).
    func updatePublicDatingAge(uid: String, age: Int) async throws {
        try assertSessionUid(uid)
        try await db.collection(FirestoreCollection.datingProfiles.rawValue)
            .document(uid)
            .setData(["age": age, "updatedAt": FieldValue.serverTimestamp()], merge: true)
    }

    private func datingPrivateSwipesRef(uid: String) -> DocumentReference {
        db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreSubcollection.datingPrivate.rawValue)
            .document("swipes")
    }

    func fetchDatingPasses(uid: String) async throws -> [String] {
        try assertSessionUid(uid)
        let snapshot = try await datingPrivateSwipesRef(uid: uid).getDocument()
        return (snapshot.get("passedIds") as? [String]) ?? []
    }

    func saveDatingPasses(uid: String, passedIds: [String]) async throws {
        try assertSessionUid(uid)
        try await datingPrivateSwipesRef(uid: uid).setData(
            ["passedIds": passedIds, "updatedAt": FieldValue.serverTimestamp()],
            merge: true
        )
    }

    func deleteDatingProfile(uid: String) async throws {
        try assertSessionUid(uid)
        try await db.collection(FirestoreCollection.datingProfiles.rawValue)
            .document(uid)
            .delete()
        try await deleteDatingPrivatePhone(uid: uid)
        try? await datingPrivateSwipesRef(uid: uid).delete()
    }

    private func datingPrivateContactRef(uid: String) -> DocumentReference {
        db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreSubcollection.datingPrivate.rawValue)
            .document(datingPrivateContactDocId)
    }

    /// The account birthday lives in the server-only user_private doc; the root copy only
    /// exists until the server moves it after sign-up.
    private func fetchAccountBirthDate(uid: String, rootData: [String: Any]? = nil) async -> Date? {
        var root = rootData
        if root == nil {
            root = try? await db.collection(FirestoreCollection.users.rawValue).document(uid).getDocument().data()
        }
        if let rootBirthDate = (root?["birthDate"] as? Timestamp)?.dateValue() {
            return rootBirthDate
        }
        guard let response = try? await FunctionsService.shared.callMap(
            function: .getCurrentUserPrivateFlags,
            requiresAppCheck: true
        ), let birthDateMs = numberValue(from: response["birthDateMs"]) else {
            return nil
        }
        return Date(timeIntervalSince1970: birthDateMs / 1000)
    }

    private func fetchDatingPrivateDetails(uid: String) async throws -> (phone: String, birthDate: Date?) {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return ("", nil) }
        try assertSessionUid(cleanUid)
        let snapshot = try await datingPrivateContactRef(uid: cleanUid).getDocument()
        let accountBirthDate = await fetchAccountBirthDate(uid: cleanUid)
        let birthDate = accountBirthDate ?? (snapshot.get("birthDate") as? Timestamp)?.dateValue()
        let privatePhone = (snapshot.get("phone") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !privatePhone.isEmpty {
            return (privatePhone, birthDate)
        }
        // Legacy fallback until the user re-saves and phone is removed from the public profile doc.
        let publicDoc = try await db.collection(FirestoreCollection.datingProfiles.rawValue)
            .document(cleanUid)
            .getDocument()
        let legacyPhone = (publicDoc.get("phone") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (legacyPhone, birthDate)
    }

    private func saveDatingPrivateDetails(uid: String, phone: String, birthDate: Date?) async throws {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return }
        try assertSessionUid(cleanUid)
        let trimmedPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        var payload: [String: Any] = [
            "phone": trimmedPhone.isEmpty ? FieldValue.delete() as Any : trimmedPhone as Any,
            "updatedAt": FieldValue.serverTimestamp()
        ]
        if let birthDate {
            payload["birthDate"] = Timestamp(date: birthDate)
        }
        try await datingPrivateContactRef(uid: cleanUid).setData(payload, merge: true)
    }

    private func deleteDatingPrivatePhone(uid: String) async throws {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUid.isEmpty else { return }
        try assertSessionUid(cleanUid)
        try await datingPrivateContactRef(uid: cleanUid).delete()
    }

    func fetchBlindDateOverview(uid: String) async throws -> BlindDateOverviewRecord {
        var isStaffExempt = false
        do {
            let response = try await FunctionsService.shared.callMap(
                function: .getCurrentUserPrivateFlags,
                requiresAppCheck: true
            )
            isStaffExempt = response["staffFeeExempt"] as? Bool ?? false
        } catch {
            if !isPermissionDenied(error) {
                throw error
            }
        }

        var status: BlindDateUserStatusRecord = .notJoined
        var matchedChatId: String?
        var formerMatchedPartnerId: String?
        var matchReleasedAt: Date?
        var myProfile: BlindDateProfileRecord?
        var paymentDetail: String?
        var isMobileMoneyPaymentPending = false
        do {
            let blindProfileDoc = try await db.collection(FirestoreCollection.blindDateProfiles.rawValue)
                .document(uid)
                .getDocument()
            status = blindDateStatus(from: blindProfileDoc.get("status") as? String)
            matchedChatId = (blindProfileDoc.get("matchedChatId") as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .nonEmpty
            formerMatchedPartnerId = (blindProfileDoc.get("formerMatchedPartnerId") as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .nonEmpty
            matchReleasedAt = (blindProfileDoc.get("matchReleasedAt") as? Timestamp)?.dateValue()
            myProfile = parseBlindDateProfile(blindProfileDoc)
            paymentDetail = (blindProfileDoc.get("paymentDetail") as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .nonEmpty
            isMobileMoneyPaymentPending = status == .awaitingPayment
                && (blindProfileDoc.get("mobileMoneyFeeCollectionOrderId") as? String)?.nonEmpty != nil
        } catch {
            if !isPermissionDenied(error) {
                throw error
            }
        }

        var activeProfiles: [BlindDateProfileRecord] = []
        var received: [BlindDateInvitationRecord] = []
        var sent: [BlindDateInvitationRecord] = []
        do {
            activeProfiles = try await fetchActiveBlindDateProfiles(currentUid: uid)
        } catch {
            if !isPermissionDenied(error) {
                throw error
            }
        }
        do {
            received = try await fetchReceivedBlindDateInvitations(uid: uid)
        } catch {
            if !isPermissionDenied(error) {
                throw error
            }
        }
        do {
            sent = try await fetchSentBlindDateInvitations(uid: uid)
        } catch {
            if !isPermissionDenied(error) {
                throw error
            }
        }
        let timeline = buildTimeline(received: received, sent: sent)
        let resolvedMatchedChatId = matchedChatId ?? resolveMatchedChatId(from: (received + sent).sorted(by: inviteSort))
        var chatIdsByPartner: [String: String] = [:]
        for invite in (received + sent).sorted(by: inviteSort).reversed() {
            let inviteStatus = normalizeStatus(invite.status)
            guard inviteStatus == "accepted" || inviteStatus == "matched",
                  let chatId = invite.matchedChatId else { continue }
            let partnerId = invite.senderId == uid ? invite.recipientId : invite.senderId
            if !partnerId.isEmpty { chatIdsByPartner[partnerId] = chatId }
        }
        let matchedPartnerId = resolvedMatchedChatId.flatMap { chatId in
            chatIdsByPartner.first { $0.value == chatId }?.key
        }

        return BlindDateOverviewRecord(
            status: status,
            isStaffExempt: isStaffExempt,
            matchedChatId: resolvedMatchedChatId,
            formerMatchedPartnerId: formerMatchedPartnerId,
            matchReleasedAt: matchReleasedAt,
            myProfile: myProfile,
            profiles: activeProfiles,
            receivedInvitations: received.filter { normalizeStatus($0.status) == "pending" },
            sentInvitations: sent,
            invitationTimeline: timeline,
            chatIdsByPartner: chatIdsByPartner,
            matchedPartnerId: matchedPartnerId,
            paymentDetail: paymentDetail,
            isMobileMoneyPaymentPending: isMobileMoneyPaymentPending
        )
    }

    /// Fires whenever my Blind Date profile or either invitation inbox changes,
    /// so payment webhooks and partner actions show up without a manual refresh.
    func observeBlindDateChanges(uid: String, onChange: @escaping () -> Void) -> [ListenerRegistration] {
        let userRef = db.collection(FirestoreCollection.users.rawValue).document(uid)
        return [
            db.collection(FirestoreCollection.blindDateProfiles.rawValue)
                .document(uid)
                .addSnapshotListener { snapshot, _ in
                    if snapshot != nil { onChange() }
                },
            userRef.collection(FirestoreSubcollection.blindDateInvitations.rawValue)
                .limit(to: 200)
                .addSnapshotListener { snapshot, _ in
                    if snapshot != nil { onChange() }
                },
            userRef.collection(FirestoreSubcollection.blindDateSentInvitations.rawValue)
                .limit(to: 200)
                .addSnapshotListener { snapshot, _ in
                    if snapshot != nil { onChange() }
                },
        ]
    }

    func fetchBlindDateStatuses(uids: [String]) async -> [String: BlindDateUserStatusRecord] {
        let unique = Array(Set(uids.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }))
        var statuses: [String: BlindDateUserStatusRecord] = [:]
        for start in stride(from: 0, to: unique.count, by: 10) {
            let ids = Array(unique[start..<min(start + 10, unique.count)])
            guard let snapshot = try? await db.collection(FirestoreCollection.blindDateProfiles.rawValue)
                .whereField(FieldPath.documentID(), in: ids)
                .getDocuments() else { continue }
            for doc in snapshot.documents {
                statuses[doc.documentID] = blindDateStatus(from: doc.get("status") as? String)
            }
        }
        return statuses
    }

    func sendDatingComment(
        currentUid: String,
        recipientId: String,
        text: String,
        senderName: String,
        senderPhotoUrl: String
    ) async throws {
        try assertSessionUid(currentUid)
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty, recipientId != currentUid else {
            throw NSError(
                domain: "DateRepository",
                code: 5010,
                userInfo: [NSLocalizedDescriptionKey: "Write a comment first."]
            )
        }
        let commentRef = db.collection(FirestoreCollection.users.rawValue)
            .document(recipientId)
            .collection(FirestoreSubcollection.datingComments.rawValue)
            .document(currentUid)
        if let lastSent = (try? await commentRef.getDocument())?.get("updatedAt") as? Timestamp,
           Date().timeIntervalSince(lastSent.dateValue()) < 24 * 60 * 60 {
            throw NSError(
                domain: "DateRepository",
                code: 5011,
                userInfo: [NSLocalizedDescriptionKey: "You already commented on this profile today. You can update your comment after 24 hours, or like them to match."]
            )
        }
        try await commentRef
            .setData([
                "senderId": currentUid,
                "senderName": String(senderName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)),
                "senderPhotoUrl": senderPhotoUrl,
                "text": String(cleanText.prefix(DatingProfileCatalog.maxCommentLength)),
                "createdAt": FieldValue.serverTimestamp(),
                "updatedAt": FieldValue.serverTimestamp(),
            ])
    }

    func observeReceivedDatingComments(
        uid: String,
        onChange: @escaping ([DatingCommentRecord]) -> Void
    ) -> ListenerRegistration {
        db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreSubcollection.datingComments.rawValue)
            .limit(to: 200)
            .addSnapshotListener { snapshot, _ in
                guard let snapshot else { return }
                let comments = snapshot.documents.compactMap { doc -> DatingCommentRecord? in
                    let data = doc.data()
                    let text = ((data["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return nil }
                    return DatingCommentRecord(
                        senderId: (data["senderId"] as? String)?.nonEmpty ?? doc.documentID,
                        senderName: (data["senderName"] as? String) ?? "",
                        senderPhotoUrl: (data["senderPhotoUrl"] as? String) ?? "",
                        text: text,
                        createdAt: ((data["updatedAt"] as? Timestamp) ?? (data["createdAt"] as? Timestamp))?.dateValue()
                    )
                }
                onChange(comments.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) })
            }
    }

    func deleteDatingComment(ownerUid: String, senderId: String) async throws {
        try assertSessionUid(ownerUid)
        try await db.collection(FirestoreCollection.users.rawValue)
            .document(ownerUid)
            .collection(FirestoreSubcollection.datingComments.rawValue)
            .document(senderId)
            .delete()
    }

    /// Liking back makes a match but no chat; chatting happens on Blind Date.
    func acceptDatingLoopLike(currentUid: String, senderId: String) async throws {
        try assertSessionUid(currentUid)
        try await db.collection(FirestoreCollection.users.rawValue)
            .document(currentUid)
            .collection(FirestoreSubcollection.invitations.rawValue)
            .document(senderId)
            .setData([
                "status": "accepted",
                "lastUpdatedAt": FieldValue.serverTimestamp(),
            ], merge: true)
    }

    func updateBlindDateProfile(
        uid: String,
        name: String,
        bio: String,
        gender: DatingGender,
        lookingFor: DatingLookingFor? = nil,
        existingMediaUrls: [String],
        newMedia: [DateMediaUpload],
        onUploadProgress: ((Int, Int) -> Void)? = nil
    ) async throws {
        try assertSessionUid(uid)
        try await ensureAppCheckTokenReady()

        var mediaUrls = existingMediaUrls
        let uploadTotal = newMedia.count
        for (index, media) in newMedia.enumerated() {
            let path = "\(StorageFolder.blindDateMedia.rawValue)/\(uid)/\(UUID().uuidString).\(media.fileExtension)"
            let url = try await uploadBinary(data: media.data, path: path, contentType: media.contentType)
            mediaUrls.append(url)
            onUploadProgress?(index + 1, uploadTotal)
        }

        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBio = bio.trimmingCharacters(in: .whitespacesAndNewlines)
        let profilePictureUrl = mediaUrls.first ?? ""

        var payload: [String: Any] = [
            "bio": cleanBio,
            "gender": gender.rawValue,
            "media": mediaUrls,
            "profilePictureUrl": profilePictureUrl,
            "updatedAt": FieldValue.serverTimestamp(),
        ]
        if !cleanName.isEmpty {
            payload["name"] = cleanName
        }

        let profileRef = db.collection(FirestoreCollection.blindDateProfiles.rawValue).document(uid)
        try await profileRef.setData(payload, merge: true)
        // Separate write so a backend without the `lookingFor` rule never blocks the profile save.
        if let lookingFor {
            try? await profileRef.updateData(["lookingFor": lookingFor.rawValue])
        }
    }

    func updateDatingLookingFor(uid: String, lookingFor: DatingLookingFor) async throws {
        try assertSessionUid(uid)
        try await db.collection(FirestoreCollection.datingProfiles.rawValue)
            .document(uid)
            .setData(
                [
                    "lookingFor": lookingFor.rawValue,
                    "updatedAt": FieldValue.serverTimestamp(),
                ],
                merge: true
            )
    }

    func fetchBlindDatePaymentPreview(uid: String) async throws -> BlindDatePaymentPreviewRecord {
        let feeData = try await FunctionsService.shared.callMap(
            function: .getPublicCommerceFeeSettings,
            requiresAppCheck: true
        )
        let paymentMethodsSnapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreSubcollection.paymentMethods.rawValue)
            .getDocuments()

        let fee = numberValue(from: feeData["blindDateFeeUsd"])
            ?? numberValue(from: feeData["blindDateFee"])
            ?? 0.0

        let hasVerifiedMobileMoney = paymentMethodsSnapshot.documents.contains { document in
            let data = document.data()
            let type = ((data["type"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return type == "MOBILE_MONEY" && (data["phoneOwnershipVerified"] as? Bool) == true
        }
        let mobileMoney = await fetchBlindDateMobileMoneyOption(
            kind: "BLIND_DATE_JOIN",
            fallbackHasVerifiedMethod: hasVerifiedMobileMoney
        )

        return BlindDatePaymentPreviewRecord(
            feeUsd: max(0, fee),
            hasReadyCardFundingMethod: true,
            cardFundingMethodLabel: "Card · secure Stripe checkout",
            hasReadyMobileMoneyFundingMethod: mobileMoney.methodId != nil,
            mobileMoneyFundingMethodLabel: mobileMoney.label,
            mobileMoneyPaymentMethodId: mobileMoney.methodId,
            mobileMoneyLocalEstimate: mobileMoney.estimate
        )
    }

    private func fetchBlindDateMobileMoneyOption(
        kind: String,
        fallbackHasVerifiedMethod: Bool
    ) async -> (methodId: String?, label: String, estimate: String?) {
        let unavailable = fallbackHasVerifiedMethod
            ? "Mobile money is not available for this payment yet"
            : "Add verified mobile money in Wallet > Payment Methods"
        guard let response = try? await FunctionsService.shared.callMap(
            function: .getPlatformFeeMobileMoneyOptions,
            data: ["kind": kind],
            requiresAppCheck: true
        ), (response["enabled"] as? Bool) == true else {
            return (nil, unavailable, nil)
        }
        let methods = (response["methods"] as? [[String: Any]]) ?? []
        guard let method = methods.first(where: { ($0["eligible"] as? Bool) == true }),
              let methodId = (method["id"] as? String)?.nonEmpty else {
            let reason = methods.compactMap { ($0["reason"] as? String)?.nonEmpty }.first
            return (nil, reason ?? unavailable, nil)
        }
        let network = ((method["network"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let last4 = ((method["last4"] as? String) ?? "").filter(\.isNumber)
        let label = [network.isEmpty ? "Mobile money" : network, last4.isEmpty ? nil : "•••\(last4)"]
            .compactMap { $0 }
            .joined(separator: " ")
        var estimate: String?
        if let amount = numberValue(from: method["estimatedLocalAmount"]),
           let currency = (method["currency"] as? String)?.nonEmpty {
            estimate = "≈ " + amount.formatted(.currency(code: currency).precision(.fractionLength(0...2)))
        }
        return (methodId, label, estimate)
    }

    func joinBlindDate(
        uid: String,
        existingMediaUrls: [String],
        mediaData: [DateMediaUpload],
        bio: String,
        gender: DatingGender,
        lookingFor: DatingLookingFor,
        fundingPreference: BlindDateFundingPreference,
        mobileMoneyPaymentMethodId: String?
    ) async throws -> BlindDateCheckoutResult {
        try assertSessionUid(uid)
        try await ensureAppCheckTokenReady()

        var mediaUrls = existingMediaUrls
        for media in mediaData {
            let path = "\(StorageFolder.blindDateMedia.rawValue)/\(uid)/\(UUID().uuidString).\(media.fileExtension)"
            let url = try await uploadBinary(data: media.data, path: path, contentType: media.contentType)
            mediaUrls.append(url)
        }

        var payload: [String: Any] = [
            "mediaUrls": Array(mediaUrls.prefix(12)),
            "bio": bio.trimmingCharacters(in: .whitespacesAndNewlines),
            "gender": gender.rawValue,
            "lookingFor": lookingFor.rawValue,
            "paymentRail": fundingPreference.paymentRail,
        ]
        if fundingPreference == .afriexMobileMoney, let mobileMoneyPaymentMethodId {
            payload["paymentMethodId"] = mobileMoneyPaymentMethodId
        }
        let response = try await FunctionsService.shared.callMap(
            function: .joinBlindDate,
            data: payload,
            requiresAppCheck: true
        )
        return blindDateCheckoutResult(from: response, rail: fundingPreference)
    }

    func rejoinBlindDate(
        fundingPreference: BlindDateFundingPreference,
        mobileMoneyPaymentMethodId: String?
    ) async throws -> BlindDateCheckoutResult {
        var payload: [String: Any] = ["paymentRail": fundingPreference.paymentRail]
        if fundingPreference == .afriexMobileMoney, let mobileMoneyPaymentMethodId {
            payload["paymentMethodId"] = mobileMoneyPaymentMethodId
        }
        let response = try await FunctionsService.shared.callMap(
            function: .rejoinBlindDate,
            data: payload,
            requiresAppCheck: true
        )
        return blindDateCheckoutResult(from: response, rail: fundingPreference)
    }

    private func blindDateCheckoutResult(
        from response: [String: Any],
        rail: BlindDateFundingPreference
    ) -> BlindDateCheckoutResult {
        let message = (response["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
            ?? "Blind Date request submitted."
        let pending = (response["pending"] as? NSNumber)?.boolValue
            ?? (response["awaitingPayment"] as? NSNumber)?.boolValue
            ?? false
        let checkoutUrl = (response["checkoutUrl"] as? String)
            .flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return BlindDateCheckoutResult(
            charged: (response["charged"] as? NSNumber)?.boolValue ?? false,
            awaitingPayment: pending || checkoutUrl != nil,
            message: message,
            checkoutUrl: checkoutUrl,
            mobileMoneyOrderId: rail == .afriexMobileMoney ? (response["orderId"] as? String)?.nonEmpty : nil
        )
    }

    func acceptBlindDateInvitation(senderId: String) async throws -> String {
        let response = try await FunctionsService.shared.callMap(
            function: .acceptBlindDateInvitation,
            data: ["senderId": senderId],
            requiresAppCheck: true
        )
        guard let chatId = response["chatId"] as? String, !chatId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NSError(
                domain: "DateRepository",
                code: 5001,
                userInfo: [NSLocalizedDescriptionKey: "Cloud function did not return a valid chat ID."]
            )
        }
        // Older backends create this chat without `updatedAt`, which keeps it out of the inbox query.
        try? await db.collection(FirestoreCollection.chats.rawValue)
            .document(chatId)
            .updateData(["updatedAt": FieldValue.serverTimestamp()])
        return chatId
    }

    /// Opens the Blind Date chat with a Dating Loop match once both hold an active pass.
    /// Returns nil when the backend predates the callable, so callers can fall back to an invite.
    func startBlindDateMatchChat(partnerId: String) async throws -> String? {
        let response: [String: Any]
        do {
            response = try await FunctionsService.shared.callMap(
                function: .startBlindDateMatchChat,
                data: ["partnerId": partnerId],
                requiresAppCheck: true
            )
        } catch let error as NSError where error.domain == FunctionsErrorDomain
            && error.code == FunctionsErrorCode.notFound.rawValue {
            return nil
        }
        guard let chatId = (response["chatId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !chatId.isEmpty else {
            throw NSError(
                domain: "DateRepository",
                code: 5001,
                userInfo: [NSLocalizedDescriptionKey: "Cloud function did not return a valid chat ID."]
            )
        }
        return chatId
    }

    func declineBlindDateInvitation(senderId: String) async throws {
        _ = try await FunctionsService.shared.call(
            function: .declineBlindDateInvitation,
            data: ["senderId": senderId],
            requiresAppCheck: true
        )
    }

    func fetchDatingAccessFlags(
        uid: String
    ) async throws -> (canAccessDating: Bool, isBlindDateEnabled: Bool, accountBirthDate: Date?) {
        try assertSessionUid(uid)

        let userDoc = try await db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .getDocument()
        let userData = userDoc.data() ?? [:]
        let canAccessDatingFlag = (userData["canAccessDating"] as? Bool) ?? true
        let isMinor = (userData["isMinor"] as? Bool) ?? false
        let requiresParentalConsent = (userData["requiresParentalConsent"] as? Bool) ?? false
        let hasBirthDate = userData["birthDate"] != nil || (userData["birthDateOnFile"] as? Bool) == true

        let configDoc = try await db.collection(FirestoreCollection.appConfig.rawValue)
            .document("system_config")
            .getDocument()
        let isBlindDateEnabled = (configDoc.get("enableBlindDate") as? Bool) ?? true
        var accountBirthDate: Date?
        if hasBirthDate {
            accountBirthDate = await fetchAccountBirthDate(uid: uid, rootData: userData)
        }

        return (
            canAccessDating: hasBirthDate && canAccessDatingFlag && !isMinor && !requiresParentalConsent,
            isBlindDateEnabled: isBlindDateEnabled,
            accountBirthDate: accountBirthDate
        )
    }

    func sendBlindDateInvitation(currentUid: String, recipientId: String) async throws {
        guard !recipientId.isEmpty, recipientId != currentUid else {
            throw NSError(
                domain: "DateRepository",
                code: 5002,
                userInfo: [NSLocalizedDescriptionKey: "Invalid invitation target."]
            )
        }

        try await assertCanSendBlindDateInvitation(uid: currentUid, profileDoc: nil)

        let blockedUserIds = try await safetyRepository.fetchBlockedUserIds(uid: currentUid)
        if blockedUserIds.contains(recipientId) {
            throw NSError(
                domain: "DateRepository",
                code: 5006,
                userInfo: [NSLocalizedDescriptionKey: "You cannot invite a user you have blocked."]
            )
        }

        let senderProfileDoc = try await db.collection(FirestoreCollection.blindDateProfiles.rawValue)
            .document(currentUid)
            .getDocument()
        let recipientProfileDoc = try await db.collection(FirestoreCollection.blindDateProfiles.rawValue)
            .document(recipientId)
            .getDocument()

        let senderName = (senderProfileDoc.get("name") as? String)?.nonEmpty ?? "Anonymous User"
        let senderPicture = (senderProfileDoc.get("profilePictureUrl") as? String) ?? ""
        let recipientName = (recipientProfileDoc.get("name") as? String)?.nonEmpty ?? "Unknown User"
        let recipientPicture = (recipientProfileDoc.get("profilePictureUrl") as? String) ?? ""

        let incomingRef = db.collection(FirestoreCollection.users.rawValue)
            .document(recipientId)
            .collection(FirestoreSubcollection.blindDateInvitations.rawValue)
            .document(currentUid)
        let payload: [String: Any] = [
            "senderId": currentUid,
            "senderName": senderName,
            "senderProfilePictureUrl": senderPicture,
            "recipientId": recipientId,
            "recipientName": recipientName,
            "recipientProfilePictureUrl": recipientPicture,
            "status": "pending",
            "sentAt": FieldValue.serverTimestamp(),
            "updatedAt": FieldValue.serverTimestamp(),
            "respondedAt": NSNull()
        ]

        let batch = db.batch()
        batch.setData(payload, forDocument: incomingRef, merge: true)

        let sentRef = db.collection(FirestoreCollection.users.rawValue)
            .document(currentUid)
            .collection(FirestoreSubcollection.blindDateSentInvitations.rawValue)
            .document(recipientId)
        batch.setData([
            "senderId": currentUid,
            "recipientId": recipientId,
            "recipientName": recipientName,
            "recipientProfilePictureUrl": recipientPicture,
            "status": "pending",
            "sentAt": FieldValue.serverTimestamp(),
            "updatedAt": FieldValue.serverTimestamp(),
        ], forDocument: sentRef, merge: true)

        do {
            try await batch.commit()
        } catch {
            if isPermissionDenied(error) {
                throw NSError(
                    domain: "DateRepository",
                    code: 5003,
                    userInfo: [NSLocalizedDescriptionKey: "Invitation already pending or unavailable right now."]
                )
            }
            throw error
        }
    }

    /// Persists a Dating Loop like. The backing collection is shared with legacy invitations,
    /// but Dating Loop likes never create or unlock a chat by themselves.
    func sendDatingLike(
        currentUid: String,
        recipientId: String,
        superLike: Bool = false
    ) async throws -> DatingLikeWriteResult {
        try assertSessionUid(currentUid)
        guard !recipientId.isEmpty, recipientId != currentUid else {
            throw NSError(
                domain: "DateRepository",
                code: 5004,
                userInfo: [NSLocalizedDescriptionKey: "Invalid Dating Loop profile."]
            )
        }

        let blockedUserIds = try await safetyRepository.fetchBlockedUserIds(uid: currentUid)
        if blockedUserIds.contains(recipientId) {
            throw NSError(
                domain: "DateRepository",
                code: 5007,
                userInfo: [NSLocalizedDescriptionKey: "You cannot like a user you have blocked."]
            )
        }

        async let senderProfile = db.collection(FirestoreCollection.datingProfiles.rawValue)
            .document(currentUid)
            .getDocument()
        async let recipientProfile = db.collection(FirestoreCollection.datingProfiles.rawValue)
            .document(recipientId)
            .getDocument()
        let (senderProfileDoc, recipientProfileDoc) = try await (senderProfile, recipientProfile)
        guard senderProfileDoc.exists, recipientProfileDoc.exists else {
            throw NSError(
                domain: "DateRepository",
                code: 5008,
                userInfo: [NSLocalizedDescriptionKey: "This Dating Loop profile is no longer available."]
            )
        }

        let currentUserDoc = try await db.collection(FirestoreCollection.users.rawValue)
            .document(currentUid)
            .getDocument()
        let senderName =
            (currentUserDoc.get("name") as? String)?.nonEmpty
            ?? (currentUserDoc.get("username") as? String)?.nonEmpty
            ?? "A User"
        let senderPic = (currentUserDoc.get("profileImageUrl") as? String) ?? ""

        let inviteRef = db.collection(FirestoreCollection.users.rawValue)
            .document(recipientId)
            .collection(FirestoreSubcollection.invitations.rawValue)
            .document(currentUid)

        let existing = try await inviteRef.getDocument()
        if existing.exists {
            if let state = datingLoopInviteState(from: existing.data() ?? [:]) {
                return .alreadyExists(state)
            }
            throw NSError(
                domain: "DateRepository",
                code: 5005,
                userInfo: [NSLocalizedDescriptionKey: "A chat request with this member is already pending."]
            )
        }

        try await inviteRef.setData(
            [
                "senderId": currentUid,
                "senderName": senderName,
                "senderProfilePicUrl": senderPic,
                "status": "pending",
                "timestamp": FieldValue.serverTimestamp(),
                "context": superLike ? Self.datingLoopSuperLikeContext : "Dating Loop Profile"
            ],
            merge: true
        )
        return .created
    }

    static let datingLoopSuperLikeContext = "Dating Loop Super Like"

    private static func isSuperLikeContext(_ data: [String: Any]) -> Bool {
        ((data["context"] as? String) ?? "").lowercased().contains("super like")
    }

    func fetchSentDatingLoopInvitations(senderUid: String) async throws -> [String: DatingLoopInviteState] {
        let cleanSenderUid = senderUid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSenderUid.isEmpty else { return [:] }

        let snapshot: QuerySnapshot
        do {
            snapshot = try await db.collectionGroup(FirestoreCollectionGroup.invitations.rawValue)
                .whereField("senderId", isEqualTo: cleanSenderUid)
                .limit(to: 200)
                .getDocuments()
        } catch {
            if isPermissionDenied(error) {
                return [:]
            }
            throw error
        }

        return parseSentDatingLoopInvitations(from: snapshot.documents, senderUid: cleanSenderUid).states
    }

    func observeSentDatingLoopInvitations(
        senderUid: String,
        limit: Int = 200,
        onChange: @escaping (Result<SentDatingLoopLikes, Error>) -> Void
    ) -> ListenerRegistration {
        let cleanSenderUid = senderUid.trimmingCharacters(in: .whitespacesAndNewlines)
        return db.collectionGroup(FirestoreCollectionGroup.invitations.rawValue)
            .whereField("senderId", isEqualTo: cleanSenderUid)
            .limit(to: limit)
            .addSnapshotListener { snapshot, error in
                if let error {
                    onChange(.failure(error))
                    return
                }
                guard let snapshot else { return }
                let likes = self.parseSentDatingLoopInvitations(
                    from: snapshot.documents,
                    senderUid: cleanSenderUid
                )
                onChange(.success(likes))
            }
    }

    /// Dating Loop likes other members sent to `uid`, keyed by sender uid.
    func observeReceivedDatingLoopInvitations(
        uid: String,
        limit: Int = 200,
        onChange: @escaping (Result<ReceivedDatingLoopLikes, Error>) -> Void
    ) -> ListenerRegistration {
        let cleanUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        return db.collection(FirestoreCollection.users.rawValue)
            .document(cleanUid)
            .collection(FirestoreSubcollection.invitations.rawValue)
            .limit(to: limit)
            .addSnapshotListener { snapshot, error in
                if let error {
                    onChange(.failure(error))
                    return
                }
                guard let snapshot else { return }
                var states: [String: DatingLoopInviteState] = [:]
                var superLikerIds: Set<String> = []
                for doc in snapshot.documents {
                    let senderId = ((doc.get("senderId") as? String) ?? doc.documentID)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !senderId.isEmpty, senderId != cleanUid,
                          let state = self.datingLoopInviteState(from: doc.data()) else { continue }
                    states[senderId] = state
                    if Self.isSuperLikeContext(doc.data()) {
                        superLikerIds.insert(senderId)
                    }
                }
                onChange(.success(ReceivedDatingLoopLikes(states: states, superLikerIds: superLikerIds)))
            }
    }

    /// Fresh read of the Dating Loop like `senderId` sent to `recipientUid`, if any.
    func fetchReceivedDatingLoopInvitation(recipientUid: String, senderId: String) async throws -> DatingLoopInviteState? {
        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(recipientUid)
            .collection(FirestoreSubcollection.invitations.rawValue)
            .document(senderId)
            .getDocument()
        guard snapshot.exists, let data = snapshot.data() else { return nil }
        return datingLoopInviteState(from: data)
    }

    private func datingLoopInviteState(from data: [String: Any]) -> DatingLoopInviteState? {
        let context = ((data["context"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard context.contains("dating loop") else { return nil }
        let chatId = (data["matchedChatId"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nonEmpty
        switch normalizeStatus(data["status"] as? String) {
        case "accepted", "matched":
            return .accepted(chatId: chatId)
        case "pending":
            return .pending
        default:
            return nil
        }
    }

    private func parseSentDatingLoopInvitations(
        from documents: [QueryDocumentSnapshot],
        senderUid: String
    ) -> SentDatingLoopLikes {
        var states: [String: DatingLoopInviteState] = [:]
        var superLikeDates: [String: Date] = [:]
        for doc in documents {
            let context = ((doc.get("context") as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard context.contains("dating loop") else { continue }

            let recipientId = doc.reference.parent.parent?.documentID ?? ""
            guard !recipientId.isEmpty, recipientId != senderUid else { continue }
            if Self.isSuperLikeContext(doc.data()) {
                superLikeDates[recipientId] =
                    (doc.get("timestamp", serverTimestampBehavior: .estimate) as? Timestamp)?.dateValue() ?? Date()
            }

            let status = normalizeStatus(doc.get("status") as? String)
            let chatId = (doc.get("matchedChatId") as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .nonEmpty

            switch status {
            case "accepted", "matched":
                states[recipientId] = .accepted(chatId: chatId)
            case "pending":
                states[recipientId] = .pending
            default:
                continue
            }
        }
        return SentDatingLoopLikes(states: states, superLikeDates: superLikeDates)
    }

    private func fetchActiveBlindDateProfiles(currentUid: String) async throws -> [BlindDateProfileRecord] {
        let snapshot = try await db.collection(FirestoreCollection.blindDateProfiles.rawValue)
            .whereField("status", in: ["active", "ACTIVE"])
            .limit(to: 200)
            .getDocuments()

        let raw = snapshot.documents
            .compactMap(parseBlindDateProfile)
            .filter { $0.userId != currentUid }
        let activeIds = try await filterActiveRegisteredUserIds(userIds: raw.map(\.userId))
        return raw.filter { activeIds.contains($0.userId) }
    }

    private func fetchReceivedBlindDateInvitations(uid: String) async throws -> [BlindDateInvitationRecord] {
        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreSubcollection.blindDateInvitations.rawValue)
            .limit(to: 200)
            .getDocuments()

        return snapshot.documents.compactMap { parseBlindDateInvitation($0, defaultSenderId: $0.documentID, defaultRecipientId: uid) }
            .sorted(by: inviteSort)
    }

    private func fetchSentBlindDateInvitations(uid: String) async throws -> [BlindDateInvitationRecord] {
        let snapshot = try await db.collection(FirestoreCollection.users.rawValue)
            .document(uid)
            .collection(FirestoreSubcollection.blindDateSentInvitations.rawValue)
            .limit(to: 200)
            .getDocuments()

        return snapshot.documents.compactMap {
            parseBlindDateInvitation($0, defaultSenderId: uid, defaultRecipientId: $0.documentID)
        }
        .sorted(by: inviteSort)
    }

    private func buildTimeline(
        received: [BlindDateInvitationRecord],
        sent: [BlindDateInvitationRecord]
    ) -> [BlindDateTimelineItemRecord] {
        let receivedTimeline = received.map { invite in
            BlindDateTimelineItemRecord(
                id: "received:\(invite.senderId)",
                direction: .received,
                otherUserId: invite.senderId,
                otherUserName: invite.senderName.nonEmpty ?? "Unknown user",
                status: normalizeStatus(invite.status),
                sentAt: invite.sentAt,
                updatedAt: invite.updatedAt ?? invite.sentAt
            )
        }
        let sentTimeline = sent.map { invite in
            BlindDateTimelineItemRecord(
                id: "sent:\(invite.recipientId)",
                direction: .sent,
                otherUserId: invite.recipientId,
                otherUserName: invite.recipientName.nonEmpty ?? "Unknown user",
                status: normalizeStatus(invite.status),
                sentAt: invite.sentAt,
                updatedAt: invite.updatedAt ?? invite.sentAt
            )
        }

        return (receivedTimeline + sentTimeline)
            .sorted { (lhs, rhs) in
                let l = lhs.updatedAt ?? lhs.sentAt ?? .distantPast
                let r = rhs.updatedAt ?? rhs.sentAt ?? .distantPast
                return l > r
            }
    }

    private func parseDatingProfile(_ doc: DocumentSnapshot) -> DatingProfileRecord? {
        guard let data = doc.data() else { return nil }
        let uid = (data["uid"] as? String)?.nonEmpty ?? doc.documentID
        guard !uid.isEmpty else { return nil }
        let imageUrls = extractUrlArray(
            from: data,
            keys: ["imageUrls", "images", "mediaUrls", "media"]
        )
        return DatingProfileRecord(
            id: doc.documentID,
            uid: uid,
            name: (data["name"] as? String) ?? "",
            bio: (data["bio"] as? String) ?? "",
            gender: (data["gender"] as? String) ?? "",
            lookingFor: (data["lookingFor"] as? String) ?? "",
            phone: "",
            country: (data["country"] as? String) ?? "",
            imageUrls: imageUrls,
            createdAt: (data["createdAt"] as? Timestamp)?.dateValue(),
            age: numberValue(from: data["age"]).map { Int($0) },
            relationshipGoal: (data["relationshipGoal"] as? String) ?? "",
            interests: ((data["interests"] as? [Any]) ?? []).compactMap { ($0 as? String)?.nonEmpty },
            prompts: ((data["prompts"] as? [Any]) ?? []).compactMap { raw in
                guard let item = raw as? [String: Any],
                      let question = (item["question"] as? String)?.nonEmpty,
                      let answer = (item["answer"] as? String)?.nonEmpty else { return nil }
                return DatingPrompt(question: question, answer: answer)
            },
            jobTitle: (data["jobTitle"] as? String) ?? "",
            school: (data["school"] as? String) ?? ""
        )
    }

    private func parseBlindDateProfile(_ doc: QueryDocumentSnapshot) -> BlindDateProfileRecord? {
        parseBlindDateProfile(documentId: doc.documentID, data: doc.data())
    }

    private func parseBlindDateProfile(_ doc: DocumentSnapshot) -> BlindDateProfileRecord? {
        guard doc.exists, let data = doc.data() else { return nil }
        return parseBlindDateProfile(documentId: doc.documentID, data: data)
    }

    private func parseBlindDateProfile(documentId: String, data: [String: Any]) -> BlindDateProfileRecord? {
        let userId = (data["userId"] as? String)?.nonEmpty ?? documentId
        guard !userId.isEmpty else { return nil }
        let media = extractUrlArray(
            from: data,
            keys: ["media", "mediaUrls", "imageUrls", "images"]
        )
        return BlindDateProfileRecord(
            id: documentId,
            userId: userId,
            name: (data["name"] as? String) ?? "Unknown",
            gender: (data["gender"] as? String) ?? "OTHER",
            lookingFor: (data["lookingFor"] as? String)?.nonEmpty ?? DatingLookingFor.everyone.rawValue,
            profilePictureUrl: ((data["profilePictureUrl"] as? String) ?? (data["profileImageUrl"] as? String) ?? ""),
            media: media,
            bio: (data["bio"] as? String) ?? "",
            postedAt: ((data["postedAt"] as? Timestamp) ?? (data["createdAt"] as? Timestamp))?.dateValue(),
            status: (data["status"] as? String) ?? "active"
        )
    }

    private func parseBlindDateInvitation(
        _ doc: QueryDocumentSnapshot,
        defaultSenderId: String,
        defaultRecipientId: String
    ) -> BlindDateInvitationRecord? {
        let data = doc.data()
        let senderId = (data["senderId"] as? String)?.nonEmpty ?? defaultSenderId
        let recipientId = (data["recipientId"] as? String)?.nonEmpty ?? defaultRecipientId
        return BlindDateInvitationRecord(
            id: doc.documentID,
            senderId: senderId,
            senderName: (data["senderName"] as? String) ?? "",
            senderProfilePictureUrl: (data["senderProfilePictureUrl"] as? String) ?? "",
            recipientId: recipientId,
            recipientName: (data["recipientName"] as? String) ?? "",
            recipientProfilePictureUrl: (data["recipientProfilePictureUrl"] as? String) ?? "",
            status: (data["status"] as? String) ?? "pending",
            sentAt: (data["sentAt"] as? Timestamp)?.dateValue(),
            updatedAt: (data["updatedAt"] as? Timestamp)?.dateValue(),
            respondedAt: (data["respondedAt"] as? Timestamp)?.dateValue(),
            matchedChatId: (data["matchedChatId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        )
    }

    private func resolveMatchedChatId(from invitations: [BlindDateInvitationRecord]) -> String? {
        invitations
            .filter { normalizeStatus($0.status) == "accepted" || normalizeStatus($0.status) == "matched" }
            .compactMap(\.matchedChatId)
            .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private func assertCanSendBlindDateInvitation(uid: String, profileDoc: DocumentSnapshot?) async throws {
        let resolvedProfileDoc: DocumentSnapshot
        if let profileDoc {
            resolvedProfileDoc = profileDoc
        } else {
            resolvedProfileDoc = try await db.collection(FirestoreCollection.blindDateProfiles.rawValue)
                .document(uid)
                .getDocument()
        }
        let formerPartnerId = (resolvedProfileDoc.get("formerMatchedPartnerId") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !formerPartnerId.isEmpty else { return }

        if let matchReleasedAt = (resolvedProfileDoc.get("matchReleasedAt") as? Timestamp)?.dateValue(),
           Date().timeIntervalSince(matchReleasedAt) >= Self.blindDateMatchHoldInterval {
            return
        }

        let remainingDays = remainingBlindMatchHoldDays(matchReleasedAt: (resolvedProfileDoc.get("matchReleasedAt") as? Timestamp)?.dateValue())
        let suffix = remainingDays > 0 ? " You can send new invitations in about \(remainingDays) day\(remainingDays == 1 ? "" : "s")." : ""
        throw NSError(
            domain: "DateRepository",
            code: 5009,
            userInfo: [
                NSLocalizedDescriptionKey:
                    "Your previous Blind Date partner has not rejoined yet. Your match chat stays in Social Inbox.\(suffix)"
            ]
        )
    }

    private func remainingBlindMatchHoldDays(matchReleasedAt: Date?) -> Int {
        guard let matchReleasedAt else { return 3 }
        let elapsed = Date().timeIntervalSince(matchReleasedAt)
        let remaining = Self.blindDateMatchHoldInterval - elapsed
        guard remaining > 0 else { return 0 }
        return Int(ceil(remaining / (24 * 60 * 60)))
    }

    private func blindDateStatus(from raw: String?) -> BlindDateUserStatusRecord {
        let normalized = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        switch normalized {
        case "active":
            return .active
        // A legacy rejoin checkout is still a matched member who pays through rejoinBlindDate.
        case "matched", "awaiting_rejoin_payment":
            return .matched
        case "awaiting_payment":
            return .awaitingPayment
        case "expired":
            return .expired
        default:
            return .notJoined
        }
    }

    private func normalizeStatus(_ raw: String?) -> String {
        let status = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return status.isEmpty ? "pending" : status
    }

    private func inviteSort(_ lhs: BlindDateInvitationRecord, _ rhs: BlindDateInvitationRecord) -> Bool {
        let l = lhs.updatedAt ?? lhs.sentAt ?? .distantPast
        let r = rhs.updatedAt ?? rhs.sentAt ?? .distantPast
        return l > r
    }

    private func uploadImage(data: Data, path: String) async throws -> String {
        let ref = storage.reference().child(path)
        let metadata = StorageMetadata()
        metadata.contentType = "image/jpeg"

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            ref.putData(data, metadata: metadata) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }

        let url: URL = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            ref.downloadURL { url, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let url {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(
                        throwing: NSError(
                            domain: "DateRepository",
                            code: 5006,
                            userInfo: [NSLocalizedDescriptionKey: "Missing download URL"]
                        )
                    )
                }
            }
        }
        return url.absoluteString
    }

    private func uploadBinary(data: Data, path: String, contentType: String) async throws -> String {
        let ref = storage.reference().child(path)
        let metadata = StorageMetadata()
        metadata.contentType = contentType

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            ref.putData(data, metadata: metadata) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }

        let url: URL = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            ref.downloadURL { url, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let url {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(
                        throwing: NSError(
                            domain: "DateRepository",
                            code: 5007,
                            userInfo: [NSLocalizedDescriptionKey: "Missing download URL"]
                        )
                    )
                }
            }
        }
        return url.absoluteString
    }

    private func extractUrlArray(from data: [String: Any], keys: [String]) -> [String] {
        for key in keys {
            guard let value = data[key] else { continue }
            let urls = normalizeUrlArray(value)
            if !urls.isEmpty {
                return urls
            }
        }
        return []
    }

    private func normalizeUrlArray(_ value: Any) -> [String] {
        if let urls = value as? [String] {
            return urls
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }

        if let items = value as? [Any] {
            return items.compactMap { item in
                if let url = item as? String {
                    let cleaned = url.trimmingCharacters(in: .whitespacesAndNewlines)
                    return cleaned.isEmpty ? nil : cleaned
                }
                if let map = item as? [String: Any] {
                    let raw = (map["url"] as? String) ?? (map["downloadUrl"] as? String) ?? (map["mediaUrl"] as? String)
                    let cleaned = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    return cleaned.isEmpty ? nil : cleaned
                }
                return nil
            }
        }

        if let items = value as? [[String: Any]] {
            return items.compactMap { item in
                let raw = (item["url"] as? String) ?? (item["downloadUrl"] as? String) ?? (item["mediaUrl"] as? String)
                let cleaned = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return cleaned.isEmpty ? nil : cleaned
            }
        }

        return []
    }

    private func assertSessionUid(_ uid: String) throws {
        let currentUid = Auth.auth().currentUser?.uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let expectedUid = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        if expectedUid.isEmpty || currentUid == nil || currentUid != expectedUid {
            throw NSError(
                domain: "DateRepository",
                code: 5008,
                userInfo: [NSLocalizedDescriptionKey: "Session mismatch detected. Sign out and sign in again before uploading media."]
            )
        }
    }

    private func ensureAppCheckTokenReady() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            AppCheck.appCheck().token(forcingRefresh: false) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    private func filterActiveRegisteredUserIds(userIds: [String]) async throws -> Set<String> {
        let candidates = Array(Set(userIds.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }))
        if candidates.isEmpty { return [] }

        var activeIds = Set<String>()
        for chunk in candidates.chunked(into: 30) {
            let usersSnapshot = try await db.collection(FirestoreCollection.users.rawValue)
                .whereField(FieldPath.documentID(), in: chunk)
                .getDocuments()

            for doc in usersSnapshot.documents {
                let profileStatus = ((doc.get("profileStatus") as? String) ?? "active")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                let isActiveRegistered = profileStatus == "active"
                if isActiveRegistered {
                    activeIds.insert(doc.documentID)
                }
            }
        }
        return activeIds
    }

    private func isPermissionDenied(_ error: Error) -> Bool {
        let message = (error as NSError).localizedDescription.lowercased()
        return message.contains("permission_denied")
            || message.contains("insufficient permissions")
            || message.contains("missing or insufficient permissions")
    }

    private func numberValue(from value: Any?) -> Double? {
        if let value = value as? Double {
            return value
        }
        if let value = value as? Float {
            return Double(value)
        }
        if let value = value as? Int {
            return Double(value)
        }
        if let value = value as? Int64 {
            return Double(value)
        }
        if let value = value as? NSNumber {
            return value.doubleValue
        }
        if let value = value as? String {
            return Double(value.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }
}

private extension String {
    var nonEmpty: String? {
        let clean = trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : clean
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        var result: [[Element]] = []
        var index = 0
        while index < count {
            let end = Swift.min(index + size, count)
            result.append(Array(self[index..<end]))
            index += size
        }
        return result
    }
}
