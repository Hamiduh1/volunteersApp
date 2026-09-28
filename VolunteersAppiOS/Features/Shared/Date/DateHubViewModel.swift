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
    var sentDatingInvitations: [String: DatingLoopInviteState] = [:]
    var sendingDatingInvitationIds: Set<String> = []
    var sentBlindInvitations: [String: BlindDateInviteState] = [:]
    var sendingBlindInvitationIds: Set<String> = []
    var profileSaveUploadProgress: (completed: Int, total: Int)?
    var pendingDatingPhotoCount = 0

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
    var blockedUserIds: Set<String> = []
    var datingLoopToastMessage: String?

    private let user: AppSessionUser
    private let repository = DateRepository()
    private let safetyRepository = UserSafetyRepository()
    private var datingProfilesListener: ListenerRegistration?
    private var sentInvitationsListener: ListenerRegistration?
    private var datingLoopToastDismissToken = UUID()

    private var ageVerificationStorageKey: String {
        "dating.ageVerified.\(user.uid)"
    }

    init(user: AppSessionUser) {
        self.user = user
    }

    var canJoinBlindDate: Bool {
        blindStatus == .notJoined || blindStatus == .expired
    }

    var blindDateRequiresPayment: Bool {
        !isStaffExempt && blindDateFeeUsd > 0
    }

    var canAffordBlindDateFee: Bool {
        if isStaffExempt || blindDateFeeUsd <= 0 { return true }
        guard hasBlindPaymentPreview else { return false }
        return hasBlindCardFundingSource || hasBlindMobileMoneyFundingSource
    }

    var blindDateFeeLabel: String {
        currencyLabel(amount: blindDateFeeUsd, currency: "USD")
    }

    var blindDateFundingLabel: String {
        guard blindDateRequiresPayment else { return "No payment required" }
        guard hasBlindPaymentPreview else { return "Checking Payment Methods..." }
        if hasBlindCardFundingSource && hasBlindMobileMoneyFundingSource {
            return "Saved card or verified mobile money"
        }
        if hasBlindCardFundingSource { return blindDateCardFundingSourceLabel }
        return blindDateMobileMoneyFundingSourceLabel
    }

    var blindDatePaymentReadyLabel: String {
        if !blindDateRequiresPayment { return "Ready to continue" }
        return (canAffordBlindDateFee || isStaffExempt) ? "Choose a payment method to continue" : "Add a saved card or verified mobile money first"
    }

    var blindJoinButtonTitle: String {
        if isStaffExempt || blindDateFeeUsd <= 0 {
            return "Join Blind Date"
        }
        return "Continue to payment"
    }

    var blindRejoinButtonTitle: String {
        if isLoading {
            return "Rejoining..."
        }
        if isStaffExempt || blindDateFeeUsd <= 0 {
            return "Rejoin Loop"
        }
        return "Continue to payment"
    }

    var blindDateEntryFeeDisplay: String {
        if isStaffExempt { return "Staff Exempt" }
        return blindDateFeeUsd <= 0 ? "Free" : blindDateFeeLabel
    }

    var blindJoinConfirmButtonTitle: String {
        (isStaffExempt || blindDateFeeUsd <= 0) ? "Confirm & Join" : "Choose payment method"
    }

    var blindRejoinConfirmButtonTitle: String {
        (isStaffExempt || blindDateFeeUsd <= 0) ? "Confirm Rejoin" : "Choose payment method"
    }

    var blindJoinConfirmMessage: String {
        if isStaffExempt {
            return "Confirm to activate your Blind Date profile with no fee."
        }
        if blindDateFeeUsd <= 0 {
            return "Confirm to activate your Blind Date profile. No payment is required right now."
        }
        return "Choose a saved card or verified mobile money method. Card payment activates your profile once approved; mobile money activates it after you approve the prompt on your phone."
    }

    var blindRejoinConfirmMessage: String {
        if isStaffExempt {
            return "Confirm to return to the browse pool with no fee. If your match partner does not rejoin within 3 days, you can send new Blind Date invitations again."
        }
        if blindDateFeeUsd <= 0 {
            return "Confirm to return to the browse pool. No payment is required right now. If your match partner does not rejoin within 3 days, you can send new Blind Date invitations again."
        }
        return "Choose a saved card or verified mobile money method. Card payment reactivates your profile once approved; mobile money reactivates it after you approve the prompt on your phone. If your match partner does not rejoin within 3 days, you can send new Blind Date invitations again."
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
            if let genderRaw, profile.gender.uppercased() != genderRaw {
                return false
            }
            if !countryFilter.isEmpty, profile.country.trimmingCharacters(in: .whitespacesAndNewlines) != countryFilter {
                return false
            }
            return true
        }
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
            pendingPhotoCount: pendingDatingPhotoCount
        )
    }

    func datingInviteState(for recipientId: String) -> DatingLoopInviteState {
        sentDatingInvitations[recipientId] ?? .none
    }

    func blindInviteState(for recipientId: String) -> BlindDateInviteState {
        sentBlindInvitations[recipientId] ?? .none
    }

    func isSendingDatingInvitation(to recipientId: String) -> Bool {
        sendingDatingInvitationIds.contains(recipientId)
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

    func startRealtimeObservers() {
        stopRealtimeObservers()

        datingProfilesListener = repository.observeDatingProfiles(currentUid: user.uid) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let payload):
                    self.datingProfiles = payload.profiles
                    self.myDatingProfile = payload.myProfile
                    if let mine = payload.myProfile {
                        self.applyMyProfileToForm(mine)
                        self.existingBlindMediaUrls = self.mergedBlindGalleryMedia(
                            dating: mine,
                            blind: self.myBlindProfile
                        )
                    }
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

        sentInvitationsListener = repository.observeSentDatingLoopInvitations(senderUid: user.uid) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let states):
                    self.sentDatingInvitations = states
                case .failure(let error):
                    if !self.isPermissionDenied(error) {
                        self.errorMessage = AppErrorMapper.message(from: error)
                    }
                }
            }
        }
    }

    func stopRealtimeObservers() {
        datingProfilesListener?.remove()
        datingProfilesListener = nil
        sentInvitationsListener?.remove()
        sentInvitationsListener = nil
    }

    func blockDatingProfile(_ profile: DatingProfileRecord) async {
        do {
            _ = try await safetyRepository.blockUser(blocker: user, blocked: profile.asDirectoryUser())
            blockedUserIds.insert(profile.uid)
            showDatingLoopToast("\(profile.displayName) has been blocked.")
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func refreshBlockedUsers() async {
        do {
            blockedUserIds = try await safetyRepository.fetchBlockedUserIds(uid: user.uid)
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
                existingMediaUrls: existingBlindMediaUrls,
                newMedia: newMedia
            ) { completed, total in
                Task { @MainActor in
                    self.blindProfileSaveUploadProgress = (completed, total)
                }
            }

            statusMessage = "Dating and Blind Date profiles updated."
            let (profiles, mine) = try await repository.fetchDatingProfiles(currentUid: user.uid)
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
            if !canAccessDating {
                hasVerifiedAge = false
                clearAgeVerificationStorage()
            } else {
                restoreAgeVerificationIfNeeded()
            }

            await refreshBlockedUsers()

            let overview = try await repository.fetchBlindDateOverview(uid: user.uid)
            applyBlindOverview(overview)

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
                sentDatingInvitations = [:]
                sentBlindInvitations = [:]
            } else {
                errorMessage = AppErrorMapper.message(from: error)
            }
        }
    }

    func saveDatingProfile(newImageData: [Data]) async {
        guard canAccessDating else {
            errorMessage = datingAccessDeniedMessage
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
                newImageData: newImageData
            ) { completed, total in
                Task { @MainActor in
                    self.profileSaveUploadProgress = (completed, total)
                }
            }
            statusMessage = "Dating profile saved."
            pendingDatingPhotoCount = 0
            let (profiles, mine) = try await repository.fetchDatingProfiles(currentUid: user.uid)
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
    }

    private func clearBlindDatePaymentPreview() {
        hasBlindCardFundingSource = false
        blindDateCardFundingSourceLabel = "Add a saved card in Wallet > Payment Methods"
        hasBlindMobileMoneyFundingSource = false
        blindDateMobileMoneyFundingSourceLabel = "Add verified mobile money in Wallet > Payment Methods"
    }

    func deleteDatingProfile() async {
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            try await repository.deleteDatingProfile(uid: user.uid)
            myDatingProfile = nil
            clearAgeVerificationStorage()
            hasVerifiedAge = false
            profileName = ""
            profileBio = ""
            profilePhone = ""
            existingDatingImageUrls = []
            statusMessage = "Dating profile deleted."
            let (profiles, _) = try await repository.fetchDatingProfiles(currentUid: user.uid)
            datingProfiles = profiles
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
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
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            let result = try await repository.joinBlindDate(
                uid: user.uid,
                mediaData: newMediaData,
                bio: profileBio,
                gender: profileGender,
                fundingPreference: fundingPreference
            )
            statusMessage = result.message
            applyBlindOverview(try await repository.fetchBlindDateOverview(uid: user.uid))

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
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            let result = try await repository.rejoinBlindDate(fundingPreference: fundingPreference)
            statusMessage = result.message
            applyBlindOverview(try await repository.fetchBlindDateOverview(uid: user.uid))
            if let preview = try? await repository.fetchBlindDatePaymentPreview(uid: user.uid) {
                blindDateFeeUsd = preview.feeUsd
                applyBlindDatePaymentPreview(preview)
                hasBlindPaymentPreview = true
            } else {
                hasBlindPaymentPreview = false
                clearBlindDatePaymentPreview()
            }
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

    func sendDatingChatInvitation(to recipientId: String) async {
        guard canAccessDating else {
            errorMessage = datingAccessDeniedMessage
            return
        }
        guard !sendingDatingInvitationIds.contains(recipientId) else { return }
        guard datingInviteState(for: recipientId).isActionEnabled else { return }

        sendingDatingInvitationIds.insert(recipientId)
        defer { sendingDatingInvitationIds.remove(recipientId) }

        do {
            try await repository.sendDatingChatInvitation(currentUid: user.uid, recipientId: recipientId)
            sentDatingInvitations[recipientId] = .pending
            statusMessage = "Chat invitation sent."
            showDatingLoopToast("Invitation sent to \(datingProfiles.first(where: { $0.uid == recipientId })?.displayName ?? "member").")
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func acceptBlindInvitation(_ invitation: BlindDateInvitationRecord) async {
        do {
            let chatId = try await repository.acceptBlindDateInvitation(senderId: invitation.senderId)
            matchedChatId = chatId
            statusMessage = "Invitation accepted. Chat is ready."
            applyBlindOverview(try await repository.fetchBlindDateOverview(uid: user.uid))
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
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
        blindStatus = overview.status
        isStaffExempt = overview.isStaffExempt
        matchedChatId = overview.matchedChatId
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

        filteredBlindProfiles = blindProfiles.filter { profile in
            let matchesQuery = query.isEmpty || profile.name.lowercased().contains(query)
            let matchesGender = genderRaw == nil || profile.gender.uppercased() == genderRaw
            let matchesPreference = DatingPreferenceMatcher.isBlindDateCompatible(
                viewerLookingFor: profileLookingFor,
                profileGender: profile.gender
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

    private func currencyLabel(amount: Double, currency: String) -> String {
        let code = currency.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "USD" : currency
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code
        formatter.maximumFractionDigits = 2
        formatter.minimumFractionDigits = 2
        return formatter.string(from: NSNumber(value: amount)) ?? "\(code) \(String(format: "%.2f", amount))"
    }
}
