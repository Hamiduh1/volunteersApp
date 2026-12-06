import Foundation
import Combine
import FirebaseFirestore

enum SponsoredAdFundingPreference: String {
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
}

@MainActor
final class SponsoredContentViewModel: ObservableObject {
    @Published private(set) var advertisements: [AdvertisementRecord] = []
    @Published private(set) var garageSales: [GarageSaleRecord] = []
    @Published private(set) var garageShopProfiles: [GarageShopProfileRecord] = []
    @Published private(set) var blockedUserIds: Set<String> = []
    @Published private(set) var sentInvitationUserIds: Set<String> = []
    /// Public fee snapshot from `app_config/fee_settings` (ad listing USD + garage checkout rate).
    @Published private(set) var publicFees: SponsoredHubPublicFees?
    @Published private(set) var hasVerifiedMobileMoneyAdFundingMethod = false
    /// Eligible mobile money method for the ad listing fee, from the server's live corridors.
    @Published private(set) var adFeeMobileMoneyOption: PlatformFeeMobileMoneyOption?
    @Published var isLoading = false
    @Published var isSubmittingAd = false
    @Published var isSubmittingGarageSale = false
    @Published var isUpdatingGarageShopStatus = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?
    @Published var garageSaleFormError: String?
    /// 0…1 while uploading attachments for create/update ad or create garage sale.
    @Published var uploadProgressFraction: Double?
    /// Last successful `refresh(for:)` completion time (for hub “updated” copy).
    @Published private(set) var lastRefreshedAt: Date?
    /// True when public fee settings could not be loaded (lists may still be fine).
    @Published private(set) var feeSettingsUnavailable = false

    private let repository = CommunityRepository()
    private let safetyRepository = UserSafetyRepository()
    private let paymentsRepository = PaymentsRepository()
    private var advertisementsListener: ListenerRegistration?
    private var garageSalesListener: ListenerRegistration?
    private var sentInvitationsListener: ListenerRegistration?
    private var currentUser: AppSessionUser?
    private var refreshInFlight = false
    private var lastRefreshAt: Date?
    private let minRefreshInterval: TimeInterval = 1.5

    var garageShopProfilesByOwnerId: [String: GarageShopProfileRecord] {
        Dictionary(
            uniqueKeysWithValues: garageShopProfiles.compactMap { profile in
                let ownerId = profile.resolvedOwnerId
                guard !ownerId.isEmpty else { return nil }
                return (ownerId, profile)
            }
        )
    }

    func visibleAdvertisements(for viewerId: String) -> [AdvertisementRecord] {
        SponsoredHubSupport.visibleAdvertisements(
            from: advertisements,
            blockedUserIds: blockedUserIds
        )
    }

    func pendingAdvertisements(for ownerId: String) -> [AdvertisementRecord] {
        SponsoredHubSupport.pendingAdvertisements(from: advertisements, ownerId: ownerId)
    }

    /// Soonest first; collections keep this order.
    func visibleGarageSales(for viewerId: String) -> [GarageSaleRecord] {
        let now = Date()
        return SponsoredHubSupport.visibleGarageSales(
            from: garageSales,
            shopProfiles: garageShopProfilesByOwnerId,
            viewerId: viewerId,
            blockedUserIds: blockedUserIds
        )
        .sorted { GarageSaleRecord.timelineOrder($0, $1, now: now) }
    }

    func isInvitationSent(to userId: String) -> Bool {
        let cleanId = userId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else { return false }
        return sentInvitationUserIds.contains(cleanId)
    }

    func startObservers(for user: AppSessionUser) {
        currentUser = user
        stopObservers()

        advertisementsListener = repository.observeAdvertisements { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let incoming):
                    self.advertisements = incoming
                    self.refreshGarageShopProfilesIfNeeded()
                case .failure(let error):
                    if !self.isPermissionDenied(error) {
                        self.errorMessage = AppErrorMapper.message(from: error)
                    }
                }
            }
        }

        garageSalesListener = repository.observeGarageSales { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let incoming):
                    self.garageSales = incoming
                    self.refreshGarageShopProfilesIfNeeded()
                case .failure(let error):
                    if !self.isPermissionDenied(error) {
                        self.errorMessage = AppErrorMapper.message(from: error)
                    }
                }
            }
        }

        sentInvitationsListener = repository.observeSentSponsoredHubInvitations(senderUid: user.uid) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let recipientIds):
                    self.sentInvitationUserIds = recipientIds
                case .failure(let error):
                    if !self.isPermissionDenied(error) {
                        self.errorMessage = AppErrorMapper.message(from: error)
                    }
                }
            }
        }
    }

    func stopObservers() {
        advertisementsListener?.remove()
        advertisementsListener = nil
        garageSalesListener?.remove()
        garageSalesListener = nil
        sentInvitationsListener?.remove()
        sentInvitationsListener = nil
    }

    func refresh(for user: AppSessionUser) async {
        if refreshInFlight { return }
        if let last = lastRefreshAt, Date().timeIntervalSince(last) < minRefreshInterval { return }
        refreshInFlight = true
        lastRefreshAt = Date()
        currentUser = user
        isLoading = advertisements.isEmpty && garageSales.isEmpty
        errorMessage = nil
        statusMessage = nil
        defer {
            isLoading = false
            refreshInFlight = false
        }

        do {
            publicFees = try await repository.fetchSponsoredHubPublicFees()
            feeSettingsUnavailable = false
        } catch {
            publicFees = nil
            feeSettingsUnavailable = true
        }
        await refreshAdFundingAvailability(uid: user.uid)

        var encounteredErrors: [String] = []

        if advertisements.isEmpty {
            do { advertisements = try await repository.fetchAdvertisements() }
            catch { encounteredErrors.append("Ads: \(AppErrorMapper.message(from: error))") }
        }

        if garageSales.isEmpty {
            do { garageSales = try await repository.fetchGarageSales() }
            catch { encounteredErrors.append("Garage sales: \(AppErrorMapper.message(from: error))") }
        }

        await refreshGarageShopProfiles()

        do {
            blockedUserIds = try await safetyRepository.fetchBlockedUserIds(uid: user.uid)
        } catch {
            if !isPermissionDenied(error) {
                encounteredErrors.append("Blocked users: \(AppErrorMapper.message(from: error))")
            }
        }

        do {
            sentInvitationUserIds = try await repository.fetchSentSponsoredHubInvitations(senderUid: user.uid)
        } catch {
            if !isPermissionDenied(error) {
                encounteredErrors.append("Invitations: \(AppErrorMapper.message(from: error))")
            }
        }

        if !encounteredErrors.isEmpty {
            statusMessage = "Some sponsored data could not be loaded."
            if errorMessage == nil {
                errorMessage = encounteredErrors.joined(separator: "\n")
            }
        }

        lastRefreshedAt = Date()
    }

    private func refreshGarageShopProfilesIfNeeded() {
        Task { await refreshGarageShopProfiles() }
    }

    private func refreshGarageShopProfiles() async {
        let garageOwnerIds = garageSales.compactMap { sale -> String? in
            let ownerId = (sale.ownerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return ownerId.isEmpty ? nil : ownerId
        }
        do {
            garageShopProfiles = try await repository.fetchGarageShopProfiles(forOwnerIds: garageOwnerIds)
        } catch {
            garageShopProfiles = []
        }
    }

    private func isPermissionDenied(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == FirestoreErrorDomain, nsError.code == FirestoreErrorCode.permissionDenied.rawValue {
            return true
        }
        return nsError.localizedDescription.lowercased().contains("permission")
    }

    func isGarageShopPubliclyOpen(ownerId: String) -> Bool {
        SponsoredHubSupport.isGarageShopOpen(
            ownerId: ownerId,
            shopProfiles: garageShopProfilesByOwnerId
        )
    }

    func isGarageShopOpen(ownerId: String, viewerId: String) -> Bool {
        let cleanOwnerId = ownerId.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanViewerId = viewerId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanOwnerId.isEmpty, cleanOwnerId == cleanViewerId {
            return true
        }
        return SponsoredHubSupport.isGarageShopOpen(
            ownerId: cleanOwnerId,
            shopProfiles: garageShopProfilesByOwnerId
        )
    }

    func garageShopDisplayName(ownerId: String, fallback: String) -> String {
        let cleanOwnerId = ownerId.trimmingCharacters(in: .whitespacesAndNewlines)
        let profileName = garageShopProfilesByOwnerId[cleanOwnerId]?.shopName?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !profileName.isEmpty { return profileName }
        return fallback
    }

    func cancelActiveUpload() {
        repository.cancelActiveAttachmentUpload()
        uploadProgressFraction = nil
        statusMessage = "Upload canceled."
        isSubmittingAd = false
        isSubmittingGarageSale = false
    }

    func refresh() async {
        guard let currentUser else { return }
        await refresh(for: currentUser)
    }

    func clearGarageSaleFormError() {
        garageSaleFormError = nil
    }

    @discardableResult
    func createAdvertisement(
        user: AppSessionUser,
        title: String,
        description: String,
        targetUrl: String,
        ownerPhone: String,
        media: [CommunityAttachmentDraft],
        fundingPreference: SponsoredAdFundingPreference
    ) async -> BulletinPostResult? {
        isSubmittingAd = true
        errorMessage = nil
        statusMessage = nil
        uploadProgressFraction = 0
        defer {
            isSubmittingAd = false
            uploadProgressFraction = nil
        }

        do {
            let result = try await repository.createAdvertisement(
                user: user,
                title: title,
                description: description,
                targetUrl: targetUrl,
                ownerPhone: ownerPhone,
                media: media,
                fundingPreference: fundingPreference.rawValue,
                mobileMoneyPaymentMethodId: adFeeMobileMoneyOption?.methodId,
                uploadProgress: { [weak self] value in
                    Task { @MainActor in self?.uploadProgressFraction = value }
                }
            )
            switch result {
            case .posted(let message), .awaitingMobileMoney(let message): statusMessage = message
            case .checkout: break
            }
            return result
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return nil
        }
    }

    private func refreshAdFundingAvailability(uid: String) async {
        do {
            let methods = try await paymentsRepository.fetchPaymentMethods(uid: uid)
            hasVerifiedMobileMoneyAdFundingMethod = methods.contains { method in
                guard (method.type ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .uppercased() == "MOBILE_MONEY",
                      method.phoneOwnershipVerified == true,
                      (method.verificationStatus ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .uppercased() == "VERIFIED",
                      method.phoneNumber?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
                      method.network?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
                      let rawCountry = method.country?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !rawCountry.isEmpty else {
                    return false
                }

                let country = CountryDirectory.canonicalGlobalCountry(from: rawCountry)
                    ?? CountryDirectory.localizedCountryName(forRegionCode: rawCountry)
                return country.map { MobileMoneyCountryProfile.mobileMoneyDepositCountries.contains($0) } ?? false
            }
        } catch {
            // Card publishing remains available if optional mobile-money availability cannot load.
            hasVerifiedMobileMoneyAdFundingMethod = false
        }
    }

    @discardableResult
    func updateAdvertisement(
        user: AppSessionUser,
        adId: String,
        title: String,
        description: String,
        targetUrl: String,
        ownerPhone: String,
        media: [CommunityAttachmentDraft],
        retainedExistingMedia: [GarageSaleMediaRecord]? = nil
    ) async -> Bool {
        isSubmittingAd = true
        errorMessage = nil
        statusMessage = nil
        uploadProgressFraction = media.isEmpty ? nil : 0
        defer {
            isSubmittingAd = false
            uploadProgressFraction = nil
        }

        do {
            try await repository.updateAdvertisement(
                user: user,
                adId: adId,
                title: title,
                description: description,
                targetUrl: targetUrl,
                ownerPhone: ownerPhone,
                newMedia: media,
                retainedExistingMedia: retainedExistingMedia,
                uploadProgress: media.isEmpty
                    ? nil
                    : { [weak self] value in
                        Task { @MainActor in self?.uploadProgressFraction = value }
                    }
            )
            await refresh(for: user)
            statusMessage = "Advertisement updated."
            return true
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return false
        }
    }

    func loadAdFeeMobileMoneyOption() async {
        adFeeMobileMoneyOption = await PlatformFeeMobileMoney.fetchOption(
            kind: .sponsoredAd,
            hasVerifiedMethod: hasVerifiedMobileMoneyAdFundingMethod
        )
    }

    func postBulletinAd(
        user: AppSessionUser,
        draft: BulletinAdDraft,
        photos: [CommunityAttachmentDraft],
        payment: BulletinAdPayment = .card
    ) async -> BulletinPostResult? {
        isSubmittingAd = true
        errorMessage = nil
        statusMessage = nil
        uploadProgressFraction = photos.isEmpty ? nil : 0
        defer {
            isSubmittingAd = false
            uploadProgressFraction = nil
        }
        do {
            let result = try await repository.createBulletinAd(
                user: user,
                draft: draft,
                photos: photos,
                payment: payment,
                uploadProgress: { [weak self] value in
                    Task { @MainActor in self?.uploadProgressFraction = value }
                }
            )
            switch result {
            case .posted(let message), .awaitingMobileMoney(let message):
                statusMessage = message
            case .checkout:
                break
            }
            return result
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return nil
        }
    }

    @discardableResult
    func updateBulletinAd(
        user: AppSessionUser,
        ad: AdvertisementRecord,
        draft: BulletinAdDraft,
        retainedPhotos: [GarageSaleMediaRecord],
        newPhotos: [CommunityAttachmentDraft]
    ) async -> Bool {
        isSubmittingAd = true
        errorMessage = nil
        statusMessage = nil
        defer { isSubmittingAd = false }
        do {
            try await repository.updateBulletinAd(
                user: user,
                ad: ad,
                draft: draft,
                retainedPhotos: retainedPhotos,
                newPhotos: newPhotos
            )
            statusMessage = "Your ad was updated."
            return true
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return false
        }
    }

    @discardableResult
    func resolveBulletinAd(_ ad: AdvertisementRecord) async -> Bool {
        guard let adId = ad.id, !adId.isEmpty else { return false }
        errorMessage = nil
        do {
            try await repository.resolveBulletinAd(adId: adId)
            statusMessage = ad.isLostUrgent
                ? "Marked as found. The ad comes down in 24 hours."
                : "Marked as resolved. The ad comes down in 24 hours."
            return true
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return false
        }
    }

    func deleteAdvertisement(adId: String, user: AppSessionUser) async {
        errorMessage = nil
        statusMessage = nil
        do {
            try await repository.deleteAdvertisement(adId: adId)
            await refresh(for: user)
            statusMessage = "Ad deleted successfully."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    @discardableResult
    func createGarageSale(
        user: AppSessionUser,
        draft: GarageSaleDraft,
        media: [CommunityAttachmentDraft]
    ) async -> Bool {
        isSubmittingGarageSale = true
        errorMessage = nil
        garageSaleFormError = nil
        statusMessage = nil
        uploadProgressFraction = media.isEmpty ? nil : 0
        defer {
            isSubmittingGarageSale = false
            uploadProgressFraction = nil
        }

        do {
            try await repository.createGarageSale(
                user: user,
                draft: draft,
                media: media,
                uploadProgress: media.isEmpty
                    ? nil
                    : { [weak self] value in
                        Task { @MainActor in self?.uploadProgressFraction = value }
                    }
            )
            await refresh(for: user)
            statusMessage = "Your \(draft.saleType.title.lowercased()) is live."
            return true
        } catch {
            garageSaleFormError = AppErrorMapper.message(from: error)
            return false
        }
    }

    @discardableResult
    func updateGarageSale(
        user: AppSessionUser,
        sale: GarageSaleRecord,
        draft: GarageSaleDraft,
        retainedMedia: [GarageSaleMediaRecord],
        newMedia: [CommunityAttachmentDraft]
    ) async -> Bool {
        isSubmittingGarageSale = true
        garageSaleFormError = nil
        statusMessage = nil
        uploadProgressFraction = newMedia.isEmpty ? nil : 0
        defer {
            isSubmittingGarageSale = false
            uploadProgressFraction = nil
        }

        do {
            try await repository.updateGarageSale(
                user: user,
                sale: sale,
                draft: draft,
                retainedMedia: retainedMedia,
                newMedia: newMedia,
                uploadProgress: newMedia.isEmpty
                    ? nil
                    : { [weak self] value in
                        Task { @MainActor in self?.uploadProgressFraction = value }
                    }
            )
            statusMessage = "Sale updated."
            return true
        } catch {
            garageSaleFormError = AppErrorMapper.message(from: error)
            return false
        }
    }

    @discardableResult
    func endGarageSale(_ sale: GarageSaleRecord) async -> Bool {
        guard let saleId = sale.id, !saleId.isEmpty else { return false }
        errorMessage = nil
        do {
            try await repository.endGarageSale(saleId: saleId)
            statusMessage = "Sale ended. It's hidden now and removed tomorrow."
            return true
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return false
        }
    }

    @discardableResult
    func deleteGarageSale(_ sale: GarageSaleRecord) async -> Bool {
        guard let saleId = sale.id, !saleId.isEmpty else { return false }
        errorMessage = nil
        do {
            try await repository.deleteGarageSale(saleId: saleId)
            statusMessage = "Sale deleted."
            return true
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return false
        }
    }

    @discardableResult
    func updateGarageShopAvailability(
        user: AppSessionUser,
        ownerId: String,
        isOpen: Bool
    ) async -> Bool {
        let cleanOwnerId = ownerId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanOwnerId.isEmpty, cleanOwnerId == user.uid else {
            errorMessage = "Only the shop owner can change availability."
            return false
        }

        isUpdatingGarageShopStatus = true
        errorMessage = nil
        statusMessage = nil
        defer { isUpdatingGarageShopStatus = false }

        do {
            try await repository.updateGarageShopAvailability(ownerId: cleanOwnerId, isOpen: isOpen)
            await refresh(for: user)
            statusMessage = isOpen ? "Shop opened." : "Shop closed."
            return true
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return false
        }
    }

    @discardableResult
    func prepareGarageSalePayment(buyer: AppSessionUser, sale: GarageSaleRecord) -> Bool {
        let cleanSellerId = (sale.ownerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSellerId.isEmpty else {
            errorMessage = "Seller information is missing."
            return false
        }
        guard cleanSellerId != buyer.uid else {
            return false
        }
        guard isGarageShopPubliclyOpen(ownerId: cleanSellerId) else {
            errorMessage = "This garage shop is closed right now. Try again when the seller reopens."
            return false
        }
        return true
    }

    /// Returns the Stripe Checkout page, or nil with `errorMessage` set.
    func startGarageSaleCheckout(buyer: AppSessionUser, sale: GarageSaleRecord, amount: Double) async -> URL? {
        errorMessage = nil
        statusMessage = nil
        guard prepareGarageSalePayment(buyer: buyer, sale: sale), let saleId = sale.id, !saleId.isEmpty else {
            if errorMessage == nil { errorMessage = "This sale can't take payments right now." }
            return nil
        }
        guard !sale.timing().isEnded else {
            errorMessage = "This sale has ended."
            return nil
        }
        do {
            return try await repository.startGarageSaleCheckout(saleId: saleId, amount: amount)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            return nil
        }
    }

    func sendAdChatInvitation(user: AppSessionUser, ad: AdvertisementRecord) async {
        errorMessage = nil
        statusMessage = nil
        let ownerId = (ad.ownerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ownerId.isEmpty else {
            errorMessage = "Recipient info missing."
            return
        }
        guard !isInvitationSent(to: ownerId) else {
            statusMessage = "Invitation already sent to advertiser!"
            return
        }

        do {
            let message = try await repository.sendSponsoredChatInvitation(
                sender: user,
                recipientId: ownerId,
                contextLabel: "Ad: \(ad.title ?? "Advertisement")",
                duplicateMessage: "Invitation already sent to advertiser!"
            )
            sentInvitationUserIds.insert(ownerId)
            statusMessage = message
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func sendGarageSaleChatInvitation(user: AppSessionUser, sale: GarageSaleRecord) async {
        errorMessage = nil
        statusMessage = nil
        let ownerId = (sale.ownerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ownerId.isEmpty else {
            errorMessage = "Recipient info missing."
            return
        }
        guard !isInvitationSent(to: ownerId) else {
            statusMessage = "Invitation already sent to seller!"
            return
        }

        do {
            let message = try await repository.sendSponsoredChatInvitation(
                sender: user,
                recipientId: ownerId,
                contextLabel: "Garage Shop: \(sale.title ?? "Listing")",
                duplicateMessage: "Invitation already sent to seller!"
            )
            sentInvitationUserIds.insert(ownerId)
            statusMessage = message
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }
}
