import Foundation

enum FirestoreCollection: String, CaseIterable {
    case users
    case organizers
    case employers
    case events
    case jobs
    case jobPosts
    case applications
    case eventApplications = "event_applications"
    case liveSessions = "live_sessions"
    case joinRequests = "join_requests"
    case chats
    case callSessions = "call_sessions"
    case wallets
    case depositRequests = "deposit_requests"
    case payoutRequests = "payout_requests"
    case providerTransactions = "provider_transactions"
    case providerWebhooks = "provider_webhooks"
    case marketplaceItems = "marketplace_items"
    case marketplaceOrders = "marketplace_orders"
    case purchaseRequests = "purchase_requests"
    case advertisements
    case garageSales = "garage_sales"
    case garageSalePayments = "garage_sale_payments"
    case garageShopProfiles = "garage_shop_profiles"
    case appConfig = "app_config"
    case system
    case settings
    case howToUseTips
    case galleryUploads
    case generalSupportItems = "general_support_items"
    case amlCftContent = "aml_cft_content"
    case userReports = "user_reports"
    case userReportsLegacy = "userReports"
    case blindDateProfiles
    case blindDateInvitations
    case blindDateSentInvitations
    case datingProfiles = "dating_profiles"
}

enum FirestoreSubcollection: String {
    case marketplaceSaves = "marketplace_saves"
    case transactions
    case paymentMethods = "payment_methods"
    case beneficiaries
    case invitations
    case chatInvitations = "chat_invitations"
    case blockedUsers = "blocked_users"
    case blockedUsersLegacy = "blockedUsers"
    case blindDateInvitations
    case blindDateSentInvitations
    case hostedEvents
    case jokes
    case followers
    case following
    case applications
    case eventApplications = "event_applications"
    case messages
    case callLogs = "call_logs"
    /// Denormalized call log entries for Social Inbox (written by Cloud Functions only).
    case callHistory = "call_history"
    /// Tombstones for call rows the user removed from their Social Inbox feed.
    case callHistoryHidden = "call_history_hidden"
    case comments
    /// Private notes sent with a Dating Loop like; only the owner reads them.
    case datingComments = "dating_comments"
    case datingPrivate = "dating_private"
    case notifications
}

enum FirestoreCollectionGroup: String {
    case applications
    case invitations
    case jokes
}

enum CallableFunction: String, CaseIterable {
    case createCallSession
    case getAgoraRtcToken
    case applyForEvent
    case withdrawEventApplication
    case deleteOrganizerEvent
    case getMyEventLiveSessions
    case postSponsoredAd
    case requestPasswordResetLink
    case requestEmailVerificationCode
    case verifyEmailVerificationCode
    case enrollAsEmployer
    case enrollAsOrganizer
    case askAppAssistant
    case submitAIAssistantEscalation
    case bootstrapOwnerSelf
    case joinBlindDate
    case leaveBlindDate
    case updateBlindDateProfile
    case acceptBlindDateInvitation
    case startBlindDateMatchChat
    case declineBlindDateInvitation
    case rejoinBlindDate
    case sendDatingLike
    case requestMarketplacePurchase
    case getMarketplacePurchaseOutcome
    case createMarketplaceListing
    case markMarketplaceOrderDelivered
    case requestMarketplaceOrderHelp
    case respondMarketplaceOrderHelp
    case resolveMarketplaceOrder
    case requestGarageSalePurchase
    case getPlatformFeeMobileMoneyOptions
    case getSecureExchangeRate
    case getWalletTransferQuote
    case createBeneficiaryVerification
    case applyApprovedBeneficiaryVerification
    case refreshSavedBeneficiaryVerification
    case createBankRecipientVerification
    case applyApprovedBankRecipientVerification
    case initiateTransfer
    case sendToAppUser
    case payForAgentRole
    case processAgentCashIn
    case createAgentPayoutCode
    case processAgentPayout
    case cashOutAgentEarnings
    case agentLookupCustomerByPhone
    case agentStartCustomerWithdrawal
    case agentVerifyCustomerWithdrawalOtp
    case agentRequestCustomerWithdrawalApproval
    case agentGetCustomerWithdrawalSession
    case agentConfirmCustomerCashHandover
    case agentCancelCustomerWithdrawal
    case agentProcessCustomerDepositByPhone
    case agentStartCustomerMobileMoneyCollection
    case agentGetCustomerMobileMoneyCollectionSession
    case agentConfirmCustomerMobileMoneyCollectionCashHandover
    case agentCancelCustomerMobileMoneyCollection
    case cashOutOwnerRevenue
    case syncStripePlatformSettlementMirror
    case enforceProviderSettlementReportingOnly
    case addPaymentMethod
    case attachExternalAccount
    case createCardFundingSetupIntent
    case saveCardFundingMethod
    case updateBankPaymentMethod
    case initializeProviderHostedWallet
    case createUsBankAccountSetupIntent
    case addUsBankAccountFromFinancialConnections
    case requestMobileMoneyMethodVerification
    case requestExternalDeposit
    case requestMobileMoneyCashIn
    case requestMobileMoneyCashOut
    case getWalletTransferReceipt
    case sendWalletTransferReceipt
    case getRecipientPayoutMethods
    case saveAppUserReceiveRoute
    case requestMobileMoneyPhoneOtp
    case verifyMobileMoneyPhoneOtp
    case createConnectAccount
    case createConnectOnboardingLink
    case getConnectAccountStatus
    case syncConnectPayoutMethods
    case syncAfriexPayoutMethods
    case deletePaymentMethod
    case resetPayoutSetup
    case adminAddSupportAssociate
    case adminListStaffAccounts
    case adminUpdateStaffAccountStatus
    case ownerGrantAdminByEmail
    case ownerSaveFeeSettings
    case getPublicCommerceFeeSettings
    case ownerSaveSystemConfig
    case supportListUsers
    case supportGetUserAccountDetails
    case adminListPayoutRequests
    case adminListDepositRequests
    case adminReversePayoutRequestsCallable
    case adminBackfillMindLoomCommentsCount
    case createOrganizerWalletTransfer
    case claimActiveDeviceSession
    case releaseActiveDeviceSession
    case registerUserPushTokens
    case getSocialInboxPushDiagnostics
    case syncAfriexBusinessWalletMirror
    case topupAfriexSandboxBusinessWallet
    case ensureAfriexCustomer
    case getAfriexInstitutions
    case resolveAfriexInstitutionCode
    case resolveAfriexAccount
    case getAfriexRates
    case getAfriexBalance
    case createAfriexWithdrawPaymentMethod
    case createAfriexWithdrawTransaction
    case pollAfriexTransactionStatus
    case getMobileMoneySupportedCountries
    case getConversationCallAvailability
    case getConversationMessagingAvailability
    case getCurrentUserPrivateFlags
    case createLiveReplayAccessLink
    case createLiveShareAccessLink
    case deleteLiveBroadcast
    case grantLiveShareViewerAccess
}

enum StorageFolder: String {
    case profileImages = "profile_images"
    case eventImages = "event_images"
    case blindDateMedia = "blind_date_media"
    case datingImages = "dating_images"
    case galleryUploads = "gallery_uploads"
    case jokeImages = "joke_images"
    case jokeVideos = "joke_videos"
    case jokeDocs = "joke_docs"
    case jokeMisc = "joke_misc"
    case ads
    case garageSales = "garage_sales"
    /// Listing photos: `marketplace_images/{sellerUid}/{uuid}.{ext}` (see `CommunityRepository.uploadGenericAttachment`).
    case marketplaceImages = "marketplace_images"
    case chatAttachments = "chat_attachments"
}

enum FirestorePathBuilder {
    static func user(_ uid: String) -> String {
        "\(FirestoreCollection.users.rawValue)/\(uid)"
    }

    static func organizer(_ uid: String) -> String {
        "\(FirestoreCollection.organizers.rawValue)/\(uid)"
    }

    static func employer(_ uid: String) -> String {
        "\(FirestoreCollection.employers.rawValue)/\(uid)"
    }

    static func event(_ eventId: String) -> String {
        "\(FirestoreCollection.events.rawValue)/\(eventId)"
    }

    static func eventApplication(eventId: String, applicationId: String) -> String {
        "\(FirestoreCollection.events.rawValue)/\(eventId)/\(FirestoreSubcollection.applications.rawValue)/\(applicationId)"
    }

    static func job(_ jobId: String) -> String {
        "\(FirestoreCollection.jobs.rawValue)/\(jobId)"
    }

    static func jobApplication(jobId: String, volunteerUid: String) -> String {
        "\(FirestoreCollection.jobs.rawValue)/\(jobId)/\(FirestoreSubcollection.applications.rawValue)/\(volunteerUid)"
    }

    static func rootApplication(_ applicationId: String) -> String {
        "\(FirestoreCollection.applications.rawValue)/\(applicationId)"
    }
}
