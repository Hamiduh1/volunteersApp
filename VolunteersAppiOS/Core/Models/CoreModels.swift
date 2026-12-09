import Foundation
import FirebaseFirestore

enum AppUserRole: String, Codable {
    case user
    case volunteer
    case agent
    case organizer
    case employer
    case owner
    case admin
    case associate
    case support
    case supportAssociate = "support_associate"
    case unknown

    init(rawRole: String?) {
        guard let rawRole else {
            self = .unknown
            return
        }
        let normalized = rawRole
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")

        switch normalized {
        case "supportassociate", "support_associate":
            self = .supportAssociate
        case "organisation", "organization", "organiser", "event_organizer", "eventorganizer":
            self = .organizer
        case "business", "company", "company_user", "job_provider":
            self = .employer
        default:
            self = AppUserRole(rawValue: normalized) ?? .unknown
        }
    }
}

extension AppUserRole {
    var isStaff: Bool {
        switch self {
        case .owner, .admin, .associate, .support, .supportAssociate:
            return true
        default:
            return false
        }
    }

    var canAccessAgentPortal: Bool {
        self == .agent || isStaff
    }

    /// Picks the strongest dashboard role from every stored alias on `users/{uid}` plus
    /// any organizer/employer ownership signals discovered outside the user document.
    static func resolveBestMatch(
        candidates: [String?],
        hasOrganizerSignal: Bool,
        hasEmployerSignal: Bool
    ) -> AppUserRole {
        let parsed = Set(
            candidates.compactMap { candidate -> AppUserRole? in
                let role = AppUserRole(rawRole: candidate)
                return role == .unknown ? nil : role
            }
        )

        if parsed.contains(.owner) { return .owner }
        if parsed.contains(.admin) { return .admin }
        if parsed.contains(.associate) { return .associate }
        if parsed.contains(.support) { return .support }
        if parsed.contains(.supportAssociate) { return .supportAssociate }
        if parsed.contains(.organizer) { return .organizer }
        if parsed.contains(.employer) { return .employer }
        if hasOrganizerSignal && !hasEmployerSignal { return .organizer }
        if hasEmployerSignal && !hasOrganizerSignal { return .employer }
        if hasOrganizerSignal && hasEmployerSignal { return .organizer }
        if parsed.contains(.agent) { return .agent }
        if parsed.contains(.volunteer) || parsed.contains(.user) { return .volunteer }
        return .volunteer
    }

    static func roleFieldCandidates(from data: [String: Any]) -> [String?] {
        [
            data["role"] as? String,
            data["userRole"] as? String,
            data["userType"] as? String,
            data["accountType"] as? String,
            data["profileType"] as? String,
        ]
    }
}

enum ApplicationStatus: String, Codable, CaseIterable {
    case pending = "PENDING"
    case pendingPayment = "PENDING_PAYMENT"
    case viewed = "VIEWED"
    case approved = "APPROVED"
    case accepted = "ACCEPTED"
    case attended = "ATTENDED"
    case completed = "COMPLETED"
    case rejected = "REJECTED"
    case rejectedByEmployer = "REJECTED_BY_EMPLOYER"
    case withdrawn = "WITHDRAWN"
    case waitlisted = "WAITLISTED"
    case unknown = "UNKNOWN"

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self)) ?? ""
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "-", with: "_")
        self = ApplicationStatus(rawValue: normalized) ?? .unknown
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

extension ApplicationStatus {
    var displayTitle: String {
        if self == .pendingPayment { return "Payment pending" }
        return rawValue
            .replacingOccurrences(of: "_", with: " ")
            .lowercased()
            .split(separator: " ")
            .map { $0.capitalized }
            .joined(separator: " ")
    }

    var isPendingLike: Bool {
        self == .pending || self == .pendingPayment || self == .viewed || self == .waitlisted
    }

    var isApprovedLike: Bool {
        self == .approved || self == .accepted || self == .attended || self == .completed
    }

    var isRejectedLike: Bool {
        self == .rejected || self == .rejectedByEmployer || self == .withdrawn
    }
}

struct AppUser: Codable, Identifiable {
    @DocumentID var id: String?
    var uid: String?
    var username: String?
    var name: String?
    var email: String?
    var phoneNumber: String?
    var profileImageUrl: String?
    var userType: String?
    var userRole: String?
    var role: String?
    var wallet: [String: AnyCodable]?
}

struct EventRecord: Codable, Identifiable {
    @DocumentID var id: String?
    var title: String?
    var description: String?
    var category: String?
    var eventDateTime: Timestamp?
    var locationName: String?
    var locationAddress: String?
    var payment: Double?
    var eventFee: Double?
    var volunteerLimit: Int?
    var participantsCount: Int?
    var requirements: String?
    var contactInfo: String?
    var status: String?
    var isActive: Bool?
    var isDeleted: Bool?
    var closeEntries: Bool?
    var organizerId: String?
    var organizerUid: String?
    var organizerName: String?
    var createdAt: Timestamp?
    var lastUpdatedAt: Timestamp?
}

struct JobRecord: Codable, Identifiable {
    @DocumentID var id: String?
    var title: String?
    var organizationName: String?
    var jobTitle: String?
    var employerUid: String?
    var employerId: String?
    var employerName: String?
    var description: String?
    var responsibilities: [String]?
    var locationString: String?
    var locationName: String?
    var locationIsRemote: Bool?
    var category: String?
    var jobType: String?
    var date: String?
    var time: String?
    var volunteersNeeded: Int?
    var postedDate: Timestamp?
    var applicationDeadline: Timestamp?
    var status: String?
    var isActive: Bool?
    var isDeleted: Bool?
    var requiredSkills: [String]?
    var preferredSkills: [String]?
    var salaryOrCompensation: String?
    var totalSlots: Int?
    var slotsFilled: Int?
    var applicantsCount: Int?
}

struct EventApplicationRecord: Codable, Identifiable {
    @DocumentID var id: String?
    var applicationId: String?
    var eventId: String?
    var eventTitle: String?
    var volunteerId: String?
    var volunteerUid: String?
    var userId: String?
    var volunteerName: String?
    var volunteerEmail: String?
    var organizerId: String?
    var organizerUid: String?
    var status: ApplicationStatus?
    var transactionAmount: Double?
    var ticketPrice: Double?
    var ownerFeeRate: Double?
    var ownerFeeAmount: Double?
    var organizerNetAmount: Double?
    var paymentStatus: String?
    var currency: String?
    var appliedAt: Timestamp?
    var appliedDate: Timestamp?
    var paymentProcessedAt: Timestamp?
    var lastUpdatedAt: Timestamp?
}

struct JobApplicationRecord: Codable, Identifiable {
    @DocumentID var id: String?
    var applicationId: String?
    var jobId: String?
    var jobTitle: String?
    var userId: String?
    var volunteerUid: String?
    var volunteerName: String?
    var volunteerEmail: String?
    var employerUid: String?
    var employerId: String?
    var status: ApplicationStatus?
    var appliedAt: Timestamp?
    var appliedDate: Timestamp?
    var lastUpdatedAt: Timestamp?
    /// Firebase Storage path, e.g. `job_resumes/{jobId}/{uid}/{file}.pdf`
    var resumeStoragePath: String?
    var resumeDownloadUrl: String?
    var resumeFileName: String?
    var resumeUploadedAt: Timestamp?
}

struct WalletSummary {
    let balance: Double
    let currency: String
    let country: String?
    let provider: WalletProviderKind
    let providerCustomerId: String?
    let availableBalanceCents: Int?
    let pendingDebitCents: Int?
    let pendingCreditCents: Int?
    let agentEarningsBalance: Double
    let agentEarningsCurrency: String?
    let agentEarningsPendingAmount: Double?
    let agentEarningsPendingStatus: String?
    let agentEarningsLastCashoutAt: Date?

    init(
        balance: Double,
        currency: String,
        country: String? = nil,
        provider: WalletProviderKind = .internalLedger,
        providerCustomerId: String? = nil,
        availableBalanceCents: Int? = nil,
        pendingDebitCents: Int? = nil,
        pendingCreditCents: Int? = nil,
        agentEarningsBalance: Double = 0,
        agentEarningsCurrency: String? = nil,
        agentEarningsPendingAmount: Double? = nil,
        agentEarningsPendingStatus: String? = nil,
        agentEarningsLastCashoutAt: Date? = nil
    ) {
        self.balance = balance
        self.currency = currency
        self.country = country
        self.provider = provider
        self.providerCustomerId = providerCustomerId
        self.availableBalanceCents = availableBalanceCents
        self.pendingDebitCents = pendingDebitCents
        self.pendingCreditCents = pendingCreditCents
        self.agentEarningsBalance = agentEarningsBalance
        self.agentEarningsCurrency = agentEarningsCurrency
        self.agentEarningsPendingAmount = agentEarningsPendingAmount
        self.agentEarningsPendingStatus = agentEarningsPendingStatus
        self.agentEarningsLastCashoutAt = agentEarningsLastCashoutAt
    }

    /// Hosted wallet is only live once the payment provider has assigned a customer id.
    var isFullyActivatedHostedWallet: Bool {
        guard provider.isProviderHostedWallet else { return false }
        let customerId = providerCustomerId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !customerId.isEmpty
    }
}

struct HostedWalletProfileFieldStatus: Identifiable, Equatable {
    let id: String
    let title: String
    let isComplete: Bool
    let hint: String?
}

struct HostedWalletProvisioningReadiness {
    let fullName: String?
    let email: String?
    let phoneNumber: String?
    let country: String?
    let countryIso2: String?
    var hasServerVerifiedPhone: Bool = false
    let missingFields: [String]

    var isReady: Bool {
        missingFields.isEmpty
    }

    var profileFieldStatuses: [HostedWalletProfileFieldStatus] {
        [
            HostedWalletProfileFieldStatus(
                id: "full_name",
                title: "Full name",
                isComplete: hasNonEmptyValue(fullName),
                hint: "Use your real name, not an email address."
            ),
            HostedWalletProfileFieldStatus(
                id: "email",
                title: "Email",
                isComplete: hasNonEmptyValue(email),
                hint: nil
            ),
            HostedWalletProfileFieldStatus(
                id: "phone",
                title: "Phone (+country code)",
                isComplete: hasNonEmptyValue(phoneNumber) || hasServerVerifiedPhone,
                hint: "Example: +1..., +256..., or 0044..."
            ),
            HostedWalletProfileFieldStatus(
                id: "country",
                title: "Country",
                isComplete: hasNonEmptyValue(countryIso2),
                hint: "Pick a supported country in Profile."
            ),
        ]
    }

    private func hasNonEmptyValue(_ value: String?) -> Bool {
        guard let value else { return false }
        return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var missingFieldsMessage: String {
        guard !missingFields.isEmpty else {
            return "Your wallet profile is ready."
        }
        let list: String
        switch missingFields.count {
        case 1:
            list = missingFields[0]
        case 2:
            list = "\(missingFields[0]) and \(missingFields[1])"
        default:
            let head = missingFields.dropLast().joined(separator: ", ")
            list = "\(head), and \(missingFields.last ?? "")"
        }
        if missingFields.contains("full name") {
            return "Complete your profile to activate your wallet. Missing: \(list). Use a real full name, not an email address."
        }
        return "Complete your profile to activate your wallet. Missing: \(list)."
    }
}

enum WalletProviderKind: String, Codable, CaseIterable, Identifiable {
    case internalLedger = "internal"
    case afriex
    case dahabshiil
    case stripeConnect = "stripe_connect"

    var id: String { rawValue }

    var displayTitle: String {
        switch self {
        case .internalLedger: return "Wallet"
        case .afriex: return "Wallet"
        case .dahabshiil: return "Wallet"
        case .stripeConnect: return "Payouts"
        }
    }

    var isProviderHostedWallet: Bool {
        switch self {
        case .afriex, .dahabshiil:
            return true
        case .internalLedger, .stripeConnect:
            return false
        }
    }
}

enum WalletProductLaneKind: String, Codable, CaseIterable, Identifiable {
    case providerHostedWallet = "provider_hosted_wallet"
    case remittance
    case marketplacePayout = "marketplace_payout"
    case servicePayout = "service_payout"
    case eventPayout = "event_payout"

    var id: String { rawValue }
}

struct ProviderWalletMirrorRecord: Identifiable, Hashable {
    let id: String
    let userId: String
    let provider: WalletProviderKind
    let providerCustomerId: String?
    let providerWalletId: String?
    let availableBalanceCents: Int
    let pendingDebitCents: Int
    let pendingCreditCents: Int
    let currency: String
    let lastProviderSyncAt: Date?
    let lastProviderBalanceRef: String?
}

struct ProviderTransactionMirrorRecord: Identifiable, Hashable {
    let id: String
    let userId: String
    let provider: WalletProviderKind
    let providerTransactionId: String
    let lane: WalletProductLaneKind
    let type: String
    let amountCents: Int
    let currency: String
    let status: String
    let localReference: String?
    let idempotencyKey: String?
    let createdAt: Date?
    let updatedAt: Date?
}

enum AgentCustomerPortalFlowType: String, CaseIterable, Identifiable {
    case withdrawal
    case deposit
    case mobileCollection

    var id: String { rawValue }

    var title: String {
        switch self {
        case .withdrawal: return "Wallet Withdrawal"
        case .deposit: return "Wallet Deposit"
        case .mobileCollection: return "Customer Collection"
        }
    }
}

enum AgentCustomerLookupType: String, CaseIterable, Identifiable {
    case walletCustomer = "WALLET_CUSTOMER"
    case walkInCustomer = "WALK_IN_CUSTOMER"
    case reviewRequired = "REVIEW_REQUIRED"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .walletCustomer: return "Matched Member"
        case .walkInCustomer: return "Walk-In"
        case .reviewRequired: return "Review Needed"
        }
    }
}

enum AgentCustomerLookupMode: String, CaseIterable, Identifiable {
    case walletWithdrawal = "WALLET_WITHDRAWAL"
    case walletDeposit = "WALLET_DEPOSIT"
    case mobileMoneyCollection = "MM_COLLECTION"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .walletWithdrawal: return "Wallet Withdrawal"
        case .walletDeposit: return "Wallet Deposit"
        case .mobileMoneyCollection: return "Customer Collection"
        }
    }
}

enum AgentCustomerWithdrawalAuthMode: String, CaseIterable, Identifiable {
    case phoneOtp = "PHONE_OTP"
    case providerPushPin = "PROVIDER_PUSH_PIN"
    case ussdWithdrawalPin = "USSD_WITHDRAWAL_PIN"
    case manualSupportReview = "MANUAL_SUPPORT_REVIEW"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .phoneOtp: return "Phone OTP"
        case .providerPushPin: return "Provider Approval"
        case .ussdWithdrawalPin: return "USSD Withdrawal PIN"
        case .manualSupportReview: return "Manual Review"
        }
    }
}

enum AgentCustomerWithdrawalFlowStage: String, CaseIterable, Identifiable {
    case phoneCaptured = "PHONE_CAPTURED"
    case customerVerified = "CUSTOMER_VERIFIED"
    case otpSent = "OTP_SENT"
    case otpVerified = "OTP_VERIFIED"
    case customerApprovalPending = "CUSTOMER_APPROVAL_PENDING"
    case customerApproved = "CUSTOMER_APPROVED"
    case fundsReserved = "FUNDS_RESERVED"
    case cashHandoverPending = "CASH_HANDOVER_PENDING"
    case completed = "COMPLETED"
    case failed = "FAILED"
    case cancelled = "CANCELLED"
    case expired = "EXPIRED"
    case reversed = "REVERSED"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .phoneCaptured: return "Phone Captured"
        case .customerVerified: return "Customer Verified"
        case .otpSent: return "OTP Sent"
        case .otpVerified: return "OTP Verified"
        case .customerApprovalPending: return "Customer Approval Pending"
        case .customerApproved: return "Customer Approved"
        case .fundsReserved: return "Funds Reserved"
        case .cashHandoverPending: return "Cash Handover Pending"
        case .completed: return "Completed"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        case .expired: return "Expired"
        case .reversed: return "Reversed"
        }
    }

    var isTerminal: Bool {
        switch self {
        case .completed, .failed, .cancelled, .expired, .reversed:
            return true
        default:
            return false
        }
    }
}

struct AgentCustomerLookupRecord {
    let customerType: AgentCustomerLookupType
    let customerUserId: String?
    let maskedName: String
    let maskedPhoneNumber: String
    let walletCurrency: String
    let maxWithdrawableAmount: Double
    let withdrawalEnabled: Bool
    let authMode: AgentCustomerWithdrawalAuthMode
    let allowedModes: [AgentCustomerLookupMode]
    let riskFlags: [String]
}

extension AgentCustomerLookupRecord {
    var supportsWalletWithdrawal: Bool {
        customerUserId?.isEmpty == false &&
            allowedModes.contains(.walletWithdrawal) &&
            withdrawalEnabled
    }

    var supportsWalletDeposit: Bool {
        customerUserId?.isEmpty == false &&
            allowedModes.contains(.walletDeposit)
    }

    var supportsMobileMoneyCollection: Bool {
        allowedModes.contains(.mobileMoneyCollection)
    }
}

struct AgentCustomerWithdrawalSessionRecord: Identifiable {
    let id: String
    let status: String
    let flowStage: AgentCustomerWithdrawalFlowStage
    let authMode: AgentCustomerWithdrawalAuthMode
    let agentId: String
    let customerUserId: String
    let maskedCustomerName: String
    let maskedPhoneNumber: String
    let amount: Double
    let currency: String
    let localAmount: Double?
    let localCurrency: String?
    let providerReference: String?
    let otpExpiresAt: Date?
    let cashHandoverExpiresAt: Date?
    let riskFlags: [String]
    let failureReason: String?
}

enum AgentCustomerMobileMoneyCollectionFlowStage: String, CaseIterable, Identifiable {
    case collectionPending = "COLLECTION_PENDING"
    case collectionCompleted = "COLLECTION_COMPLETED"
    case completed = "COMPLETED"
    case failed = "FAILED"
    case cancelled = "CANCELLED"
    case reversed = "REVERSED"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .collectionPending: return "Collection Pending"
        case .collectionCompleted: return "Collection Completed"
        case .completed: return "Completed"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        case .reversed: return "Reversed"
        }
    }

    var isTerminal: Bool {
        switch self {
        case .completed, .failed, .cancelled, .reversed:
            return true
        case .collectionPending, .collectionCompleted:
            return false
        }
    }
}

struct AgentCustomerMobileMoneyCollectionSessionRecord: Identifiable {
    let id: String
    let status: String
    let flowStage: AgentCustomerMobileMoneyCollectionFlowStage
    let agentId: String
    let customerUserId: String?
    let customerType: AgentCustomerLookupType
    let maskedCustomerName: String
    let maskedPhoneNumber: String
    let amount: Double
    let currency: String
    let localAmount: Double?
    let localCurrency: String?
    let providerReference: String?
    let providerStatus: String?
    let providerMessage: String?
    let cashConfirmedAt: Date?
    let riskFlags: [String]
    let failureReason: String?
}

struct WalletTransactionRecord: Identifiable {
    let id: String
    let title: String
    let type: String
    let amount: Double
    let status: String
    let source: String?
    let createdAt: Date?
    let note: String?
    let recipientUserId: String?
    let recipientName: String?
    let recipientCountry: String?
    let beneficiaryId: String?
    let beneficiaryPhone: String?
    let destinationRoute: String?
    let payoutRequestId: String?
    let collectionRequestId: String?
}

extension WalletTransactionRecord {
    private var normalizedStatusCode: String {
        status.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private var normalizedSourceCode: String {
        (source ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private var reversalSignalText: String {
        [
            title,
            type,
            source ?? "",
            note ?? ""
        ]
        .joined(separator: " ")
        .lowercased()
    }

    var isTransferFundingActivity: Bool {
        if normalizedSourceCode == "TRANSFER_FUNDING" {
            return true
        }
        let combined = [title, note ?? ""]
            .joined(separator: " ")
            .lowercased()
        return combined.contains("funding pending")
            && combined.contains("transfer")
    }

    var transferFundingSignalText: String {
        [title, note ?? "", source ?? ""]
            .joined(separator: " ")
            .lowercased()
    }

    var isBankTransferFundingActivity: Bool {
        guard isTransferFundingActivity else { return false }
        let combined = transferFundingSignalText
        return combined.contains("bank funding")
            || combined.contains("bank deposit")
            || combined.contains("ach")
    }

    var isCardTransferFundingActivity: Bool {
        guard isTransferFundingActivity else { return false }
        let combined = transferFundingSignalText
        return combined.contains("card funding")
            || combined.contains("card deposit")
    }

    var normalizedActivityTypeLabel: String {
        if isTransferFundingActivity {
            return "FUNDING"
        }
        return type
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
    }

    var isPendingStatus: Bool {
        switch normalizedStatusCode {
        case "PENDING_PROVIDER", "PROCESSING_PROVIDER", "PENDING_BANK_SETTLEMENT",
             "PROCESSING_BANK_SETTLEMENT", "PENDING", "PROCESSING", "IN_PROGRESS",
             // Android pending-collection recovery includes these reconciliation states.
             "FUNDING_RECONCILIATION_REQUIRED",
             "COLLECTION_SUBMISSION_RECONCILIATION_REQUIRED",
             "PAYOUT_SUBMISSION_RECONCILIATION_REQUIRED":
            return true
        default:
            return false
        }
    }

    var isDeliveredStatus: Bool {
        if isTransferFundingActivity {
            return false
        }
        return normalizedStatusCode == "COMPLETED"
    }

    var isReturnedStatus: Bool {
        if ["REFUNDED", "REVERSED"].contains(normalizedStatusCode) {
            return true
        }
        if normalizedStatusCode == "FAILED" {
            return reversalSignalText.contains("reverse")
                || reversalSignalText.contains("refund")
                || reversalSignalText.contains("return")
                || reversalSignalText.contains("reversal")
        }
        return false
    }

    var isFailedStatus: Bool {
        normalizedStatusCode == "FAILED" && !isReturnedStatus
    }

    var normalizedPayoutStatusLabel: String {
        if isTransferFundingActivity {
            switch normalizedStatusCode {
            case "PENDING_PROVIDER", "PROCESSING_PROVIDER", "PENDING", "PROCESSING":
                return "Funding pending"
            case "FAILED":
                return isReturnedStatus ? "Funds returned" : "Funding not completed"
            case "REFUNDED", "REVERSED":
                return "Funds returned"
            case "COMPLETED":
                return "Funding confirmed"
            default:
                break
            }
        }

        switch normalizedStatusCode {
        case "PENDING_PROVIDER", "PROCESSING_PROVIDER", "PENDING", "PROCESSING":
            return "Pending"
        case "FAILED":
            return isReturnedStatus ? "Funds returned" : "Not completed"
        case "REFUNDED", "REVERSED":
            return "Funds returned"
        case "COMPLETED":
            return "Delivered"
        case "FUNDING_RECONCILIATION_REQUIRED", "PAYOUT_RECONCILIATION_REQUIRED",
             "COLLECTION_SUBMISSION_RECONCILIATION_REQUIRED", "PAYOUT_QUEUE_RECONCILIATION_REQUIRED",
             "PAYOUT_SUBMISSION_RECONCILIATION_REQUIRED":
            return "Needs support"
        default:
            guard !normalizedStatusCode.isEmpty else { return "Unknown" }
            return normalizedStatusCode
                .lowercased()
                .replacingOccurrences(of: "_", with: " ")
                .split(separator: " ")
                .map { $0.capitalized }
                .joined(separator: " ")
        }
    }
}

enum WalletTransferReceiptProgressState: String {
    case pending = "PENDING"
    case inProgress = "IN_PROGRESS"
    case delivered = "DELIVERED"
    case failed = "FAILED"

    var title: String {
        switch self {
        case .pending: return "Initiated"
        case .inProgress: return "In progress"
        case .delivered: return "Delivered"
        case .failed: return "Declined"
        }
    }

    var isTerminal: Bool {
        self == .delivered || self == .failed
    }
}

enum WalletTransferReceiptLane: String {
    case appUser = "APP_USER"
    case mobileMoney = "MOBILE_MONEY"
    case bankAccount = "BANK_ACCOUNT"

    var title: String {
        switch self {
        case .appUser: return "App user transfer"
        case .mobileMoney: return "Mobile money transfer"
        case .bankAccount: return "Bank account transfer"
        }
    }
}

struct WalletTransferReceiptRecord: Identifiable, Equatable {
    let id: String
    let payoutRequestId: String?
    let lane: WalletTransferReceiptLane
    let progressState: WalletTransferReceiptProgressState
    let amount: Double
    let currency: String
    let transferFeeAmount: Double?
    let transferFeeCurrency: String?
    let totalDebitAmount: Double?
    let totalDebitCurrency: String?
    let localAmount: Double?
    let localCurrency: String?
    let recipientName: String
    let recipientDetail: String?
    let recipientCountry: String?
    let deliveryMethod: String
    let deliveryRoute: String?
    let fundingMethod: String
    let recipientGets: String?
    let customerName: String?
    let customerEmail: String?
    let customerPhone: String?
    let reference: String?
    let providerReference: String?
    let status: String
    let providerStatus: String?
    let statusMessage: String
    let createdAt: Date
    let updatedAt: Date?

    var title: String {
        progressState.title
    }

    var subtitle: String {
        switch progressState {
        case .pending:
            return "Your transfer has been initiated."
        case .inProgress:
            return "Your transfer is in progress."
        case .delivered:
            return "Your transfer was delivered successfully."
        case .failed:
            return "The transfer was not completed."
        }
    }

    var canRefreshStatus: Bool {
        payoutRequestId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    var isFailure: Bool {
        progressState == .failed
    }
}

struct WalletTransferReceiptDeliveryResult: Equatable {
    let deliveredChannels: [String]
    let skippedChannels: [String]
    let message: String
}

struct OrganizerDashboardSnapshot {
    let organizerName: String
    let canGoLive: Bool
    let eventCount: Int
    let totalVolunteers: Int
    let totalEarnings: Double
}

struct OrganizerSummaryEventItem: Identifiable {
    let id: String
    let eventId: String
    let title: String
    let date: Date?
    let volunteerLimit: Int
    let appliedCount: Int
    let pendingCount: Int
    let approvedCount: Int
    let rejectedCount: Int
    let totalEarnings: Double
}

struct OrganizerProfileSetupRecord {
    let uid: String
    let name: String
    let email: String
    let organizationName: String
    let bio: String
    let location: String
    let phoneNumber: String
    let country: String
    let isPhoneVerified: Bool
    let profileImageUrl: String?
}

struct EmployerProfileSetupRecord {
    let uid: String
    let name: String
    let email: String
    let organizationName: String
    let contactEmail: String
    let description: String
    let profileImageUrl: String?
}

struct ChatConversationRecord: Codable, Identifiable {
    /// Firestore document id for the conversation.
    /// We do **not** use `@DocumentID` here because the app also constructs this model manually
    /// (calls, fallbacks, synthetic records). `@DocumentID` logs a warning whenever a non-nil
    /// value is set, even when that value is intentionally the document id.
    var id: String?
    var chatType: String?
    var groupName: String?
    var groupPhotoUrl: String?
    var groupCreatorId: String?
    var participants: [String]?
    var exitedParticipantIds: [String]?
    /// Stable `uidA_uidB` key for direct-chat lookup after invitation acceptance.
    var participantPairKey: String?
    /// Denormalized display names keyed by user id for inbox search.
    var participantDisplayNames: [String: String]?
    var otherParticipantId: String?
    var otherParticipantName: String?
    var otherParticipantProfilePicUrl: String?
    var lastMessage: String?
    var lastMessageText: String?
    /// Denormalized sender of the last preview message; when not `currentUid`, inbox can skip an extra `messages` read.
    var lastMessageSenderId: String?
    var lastMessageId: String?
    /// Android-style preview type: `TEXT`, `IMAGE`, `VIDEO`.
    var lastMessageType: String?
    var lastMessageDelivered: Bool?
    var lastMessageRead: Bool?
    var lastMessageTimestamp: Timestamp?
    var updatedAt: Timestamp?
    var lastCallType: String?
    var lastCallStatus: String?
    var lastCallTimestamp: Timestamp?
    var lastCallInitiatorId: String?
    var lastCallReceiverId: String?
}

struct ChatMessageRecord: Codable, Identifiable {
    /// Firestore document id for the message.
    /// Kept as a plain field (not `@DocumentID`) to avoid noisy runtime warnings when the app
    /// assigns ids manually after decoding / during fallbacks.
    var id: String?
    var senderId: String?
    var senderDisplayName: String?
    var messageText: String?
    var text: String?
    var timestamp: Timestamp?
    var isRead: Bool?
    /// Per-recipient delivery receipts. Keys are user ids; values are server timestamps.
    /// Used for "double tick" status in 1:1 chats (and can be extended for groups later).
    var deliveredTo: [String: Timestamp]?
    /// Per-recipient read receipts. Keys are user ids; values are server timestamps.
    var readBy: [String: Timestamp]?

    /// Android-style type: `TEXT`, `IMAGE`, `VIDEO` (optional; iOS also sets `mediaType` for media).
    var messageType: String?
    /// Client-side send time for ordering when `timestamp` lags.
    var clientSentAtMs: Int64?
    /// Android field name for Storage object path (mirrors `mediaStoragePath` when written by iOS).
    var storagePath: String?

    // Media attachment (optional)
    var mediaUrl: String?
    /// "image" | "video"
    var mediaType: String?
    var mediaStoragePath: String?
    var replyToMessageId: String?
    var replyToText: String?
    var replyToSenderId: String?
    var replyToSenderName: String?
    var isDeleted: Bool?
    var deletedAt: Timestamp?
    var deletedBy: String?
}

struct DirectoryUserRecord: Identifiable, Hashable {
    let id: String
    let uid: String
    let name: String
    let email: String
    let username: String
    let phoneNumber: String
    let profileImageUrl: String?
}

struct BlockedUserRecord: Identifiable, Hashable {
    let id: String
    let blockedUid: String
    let name: String
    let email: String
    let username: String
    let phoneNumber: String
    let profileImageUrl: String?
    let createdAt: Timestamp?
}

struct UserInvitationRecord: Codable, Identifiable {
    /// Firestore document id for the invitation.
    /// Plain field (not `@DocumentID`) because the app constructs invitations manually from snapshots.
    var id: String?
    var senderId: String?
    var senderName: String?
    var inviterName: String?
    var senderEmail: String?
    var senderProfileImageUrl: String?
    var status: String?
    var source: String?
    var context: String?
    var matchedChatId: String?
    var timestamp: Timestamp?
}

enum LiveViewAccessMode: String, Codable, CaseIterable, Identifiable {
    case `public` = "public"
    case followersOnly = "followers_only"
    case inviteOnly = "invite_only"
    case acceptedEventVolunteers = "accepted_event_volunteers"

    var id: String { rawValue }

    init(rawValue: String?) {
        let normalized = (rawValue ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        self = LiveViewAccessMode(rawValue: normalized) ?? .public
    }

    var title: String {
        switch self {
        case .public: return "Everyone"
        case .followersOnly: return "Followers"
        case .inviteOnly: return "Invite Only"
        case .acceptedEventVolunteers: return "Accepted Event Guests"
        }
    }

    var detail: String {
        switch self {
        case .public: return "Anyone signed in can watch live."
        case .followersOnly: return "Only followers can watch live."
        case .inviteOnly: return "Only invited or approved viewers can watch."
        case .acceptedEventVolunteers: return "Only accepted event guests can watch."
        }
    }

    /// Restricted streams can't be opened from a MindLoom card or an unsigned link.
    var isOpenToFeedAudience: Bool {
        self == .public || self == .followersOnly
    }
}

enum LiveStageAccessMode: String, Codable, CaseIterable, Identifiable {
    case hostOnly = "host_only"
    case requestToJoin = "request_to_join"
    case approvedVolunteers = "approved_volunteers"
    case openToAcceptedVolunteers = "open_to_accepted_volunteers"

    var id: String { rawValue }

    init(rawValue: String?) {
        let normalized = (rawValue ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        self = LiveStageAccessMode(rawValue: normalized) ?? .requestToJoin
    }

    var title: String {
        switch self {
        case .hostOnly: return "Host Only"
        case .requestToJoin: return "Request To Join"
        case .approvedVolunteers: return "Host Approved Guests"
        case .openToAcceptedVolunteers: return "Accepted Event Guests"
        }
    }

    var detail: String {
        switch self {
        case .hostOnly: return "Only the broadcaster can publish audio or video."
        case .requestToJoin: return "Viewers can ask to join the stage for host approval."
        case .approvedVolunteers: return "Only host-approved guests can publish audio or video."
        case .openToAcceptedVolunteers: return "Accepted event guests can join the stage directly."
        }
    }

    var supportsInviteOnlyAudienceEntry: Bool {
        switch self {
        case .requestToJoin, .approvedVolunteers:
            return true
        case .hostOnly, .openToAcceptedVolunteers:
            return false
        }
    }
}

enum LiveReplayVisibility: String, Codable, CaseIterable, Identifiable {
    case ownerOnly = "owner_only"
    case sharedLink = "shared_link"
    case followersOnly = "followers_only"
    case `public` = "public"

    var id: String { rawValue }

    init(rawValue: String?) {
        let normalized = (rawValue ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        self = LiveReplayVisibility(rawValue: normalized) ?? .ownerOnly
    }

    var title: String {
        switch self {
        case .ownerOnly: return "Owner Only"
        case .sharedLink: return "Shared Link"
        case .followersOnly: return "Followers"
        case .public: return "Public"
        }
    }

    var detail: String {
        switch self {
        case .ownerOnly: return "Only the host can open the replay after the stream ends."
        case .sharedLink: return "Replay opens only through the saved share link."
        case .followersOnly: return "Followers can open the replay after the stream ends."
        case .public: return "Anyone signed in can open the replay after the stream ends."
        }
    }

    /// MindLoom feed viewers can only play replays that are open to followers or everyone.
    var isWatchableFromMindLoom: Bool {
        self == .public || self == .followersOnly
    }

    /// Replay audience defaults to no wider than followers, since a recording outlives the moment;
    /// the host can still opt into a public replay.
    static func defaultValue(for viewAccessMode: LiveViewAccessMode) -> LiveReplayVisibility {
        switch viewAccessMode {
        case .public: return .followersOnly
        case .followersOnly: return .followersOnly
        case .inviteOnly: return .sharedLink
        case .acceptedEventVolunteers: return .ownerOnly
        }
    }

    /// The server only honours replay share links while visibility allows link access.
    var allowsLinkSharing: Bool {
        self == .sharedLink || self == .public
    }
}

enum LiveSessionSourceType: String, Codable {
    case standalone = "standalone"
    case organizerEvent = "organizer_event"
    case mindLoom = "mindloom"

    init(rawValue: String?) {
        let normalized = (rawValue ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        // Android stores organizer-event streams as "event".
        if normalized == "event" {
            self = .organizerEvent
            return
        }
        self = LiveSessionSourceType(rawValue: normalized) ?? .standalone
    }
}

enum LiveJoinRequestStatus: String, Codable, CaseIterable, Identifiable {
    case pending
    case accepted
    case rejected
    case canceled

    var id: String { rawValue }

    init(rawValue: String?) {
        let normalized = (rawValue ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        self = LiveJoinRequestStatus(rawValue: normalized) ?? .pending
    }

    var title: String {
        rawValue
            .replacingOccurrences(of: "_", with: " ")
            .capitalized
    }
}

enum LiveRtcJoinRole: String {
    case viewer = "viewer"
    case publisher = "publisher"
}

struct LiveSessionStartConfiguration {
    var viewAccessMode: LiveViewAccessMode = .public
    var stageAccessMode: LiveStageAccessMode = .requestToJoin
    var replayVisibility: LiveReplayVisibility = .ownerOnly
    var notifyFollowers: Bool = true
    var sourceType: LiveSessionSourceType = .standalone
    var sourceId: String? = nil
}

struct LiveSessionRecord: Codable, Identifiable {
    @DocumentID var id: String?
    var agoraChannelName: String?
    var hostId: String?
    var hostUid: String?
    var hostName: String?
    var hostUsername: String?
    var title: String?
    var status: String?
    var chatEnabled: Bool?
    var sourceType: String?
    var sourceId: String?
    var viewAccessMode: String?
    var stageAccessMode: String?
    var replayVisibility: String?
    var notifyFollowers: Bool?
    var sharePath: String?
    var shareUrl: String?
    var createdAt: Timestamp?
    var startTime: Timestamp?
    var updatedAt: Timestamp?
    var endedAt: Timestamp?
    var archiveStatus: String?
    var archiveUploadStatus: String?
    var archivePlaybackUrl: String?
    var archivePrimaryFile: String?
    var archiveFileCount: Int?
    var archiveResourceId: String?
    var archiveSid: String?
    var archiveRecorderUid: String?
    var archiveObjectPrefix: String?
    var archiveStartedAt: Timestamp?
    var archiveStoppedAt: Timestamp?
    var archiveReadyAt: Timestamp?
    var archiveError: String?
    var isReplayArchiveReady: Bool {
        (archiveStatus ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased() == "READY"
            && !(archivePrimaryFile ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

extension LiveSessionRecord {
    var resolvedViewAccessMode: LiveViewAccessMode {
        LiveViewAccessMode(rawValue: viewAccessMode)
    }

    var resolvedStageAccessMode: LiveStageAccessMode {
        LiveStageAccessMode(rawValue: stageAccessMode)
    }

    var resolvedReplayVisibility: LiveReplayVisibility {
        LiveReplayVisibility(rawValue: replayVisibility)
    }

    var resolvedSourceType: LiveSessionSourceType {
        LiveSessionSourceType(rawValue: sourceType)
    }

    var followerNotificationsEnabled: Bool {
        notifyFollowers ?? true
    }
}

struct LiveRoomCommentRecord: Identifiable, Hashable {
    let id: String
    let authorId: String
    let authorName: String
    let text: String
    let createdAt: Date?
}

struct LiveViewerPresenceRecord: Identifiable, Hashable {
    let id: String
    let userId: String
    let displayName: String
    let role: String
    let isVisibleToAudience: Bool
    let joinedAt: Date?
    let lastSeenAt: Date?
}

struct LiveBlockedViewerRecord: Identifiable, Hashable {
    let id: String
    let userId: String
    let displayName: String
    let blockedByUid: String
    let createdAt: Date?
}

struct LiveJoinRequestRecord: Identifiable, Hashable {
    let id: String
    let streamId: String
    let hostId: String
    let volunteerId: String
    let volunteerName: String
    let status: LiveJoinRequestStatus
    let requestedRole: LiveRtcJoinRole
    let createdAt: Date?
    let updatedAt: Date?
}

struct PaymentMethodRecord: Codable, Identifiable {
    @DocumentID var id: String? = nil
    var type: String? = nil
    var label: String? = nil
    var isDefault: Bool? = nil
    var brand: String? = nil
    var last4: String? = nil
    var holderName: String? = nil
    var cardHolderName: String? = nil
    var cardNumber: String? = nil
    var cardCountry: String? = nil
    var expiryDate: String? = nil
    var status: String? = nil
    var accountHolderName: String? = nil
    var bankName: String? = nil
    var accountNumber: String? = nil
    var routingNumber: String? = nil
    var network: String? = nil
    var country: String? = nil
    var dialCode: String? = nil
    var currency: String? = nil
    var registeredName: String? = nil
    var phoneNumber: String? = nil
    var verificationStatus: String? = nil
    var verificationMethod: String? = nil
    var lastVerificationError: String? = nil
    var providerResolvedName: String? = nil
    var accountNameVerified: Bool? = nil
    var accountRouteVerified: Bool? = nil
    var appUserReceiveRouteVerified: Bool? = nil
    var appUserReceiveRouteLabel: String? = nil
    /// Afriex resolve marker (e.g. PENDING_AFRIEX_PAYOUT_VALIDATION or
    /// AFRIEX_RESOLVE_UNAVAILABLE_CUSTOMER_CONFIRMED).
    var providerRouteValidation: String? = nil
    /// Confirmed only after Afriex creates the destination payment method used for payouts.
    var providerDestinationVerified: Bool? = nil
    var providerDestinationSyncStatus: String? = nil
    var lastProviderDestinationSyncError: String? = nil
    var externalAccountId: String? = nil
    var chargePaymentMethodId: String? = nil
    var stripePaymentMethodId: String? = nil
    var chargeSourceId: String? = nil
    var providerSourcePaymentMethodId: String? = nil
    var sourceId: String? = nil
    var afriexCustomerId: String? = nil
    var providerCustomerId: String? = nil
    var afriexDestinationPaymentMethodId: String? = nil
    var providerDestinationPaymentMethodId: String? = nil
    var destinationId: String? = nil
    var institutionCode: String? = nil
    var providerInstitutionCode: String? = nil
    var afriexInstitutionCode: String? = nil
    var mobileMoneyInstitutionCode: String? = nil
    var providerChannel: String? = nil
    var afriexProviderChannel: String? = nil
    var chargeCustomerId: String? = nil
    var chargeSourceStatus: String? = nil
    var achDebitEnabled: Bool? = nil
    var achCreditEnabled: Bool? = nil
    var requiresRelinkForCharges: Bool? = nil
    var requiresPayoutSetup: Bool? = nil
    var lastPayoutAttachError: String? = nil
    var phoneOwnershipVerified: Bool? = nil
    var payoutReady: Bool? = nil
}

struct PayoutSetupStatusRecord {
    let hasAccount: Bool
    let detailsSubmitted: Bool
    let payoutsEnabled: Bool
    let chargesEnabled: Bool
    let currentlyDue: [String]
    let eventuallyDue: [String]
    /// Commerce products already tagged on this one Stripe Express account.
    let commerceServices: [String]

    init(
        hasAccount: Bool,
        detailsSubmitted: Bool,
        payoutsEnabled: Bool,
        chargesEnabled: Bool,
        currentlyDue: [String],
        eventuallyDue: [String],
        commerceServices: [String] = []
    ) {
        self.hasAccount = hasAccount
        self.detailsSubmitted = detailsSubmitted
        self.payoutsEnabled = payoutsEnabled
        self.chargesEnabled = chargesEnabled
        self.currentlyDue = currentlyDue
        self.eventuallyDue = eventuallyDue
        self.commerceServices = commerceServices
    }
}

struct CallLogRecord: Codable, Identifiable {
    /// Plain field because Social Inbox builds call rows from both per-user fan-out docs
    /// and legacy chat subcollection docs. `@DocumentID` logs whenever we set this manually.
    var id: String?
    var chatId: String?
    var callerId: String?
    var receiverId: String?
    var participantIds: [String]?
    var peerUid: String?
    var peerName: String?
    var groupName: String?
    var isGroupCall: Bool?
    var isGroup: Bool?
    var type: String? // audio | video
    var callType: String?
    var direction: String? // incoming | outgoing
    var status: String? // dialed | received | missed | rejected
    var startedAt: Timestamp?
    var endedAt: Timestamp?
    var durationSec: Int?
    var durationSeconds: Int?
}

extension ChatConversationRecord {
    var isGroupChat: Bool {
        let normalizedType = (chatType ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return normalizedType == "group"
    }

    var activeParticipantIds: [String] {
        let all = participants ?? []
        let exited = Set(exitedParticipantIds ?? [])
        return all.filter { !exited.contains($0) }
    }

    var searchableInboxText: String {
        var tokens: [String] = []
        if let otherParticipantName { tokens.append(otherParticipantName) }
        if let otherParticipantId { tokens.append(otherParticipantId) }
        if let groupName { tokens.append(groupName) }
        if let id { tokens.append(id) }
        if let lastMessage { tokens.append(lastMessage) }
        if let lastMessageText { tokens.append(lastMessageText) }
        tokens.append(contentsOf: participants ?? [])
        tokens.append(contentsOf: participantDisplayNames.map { Array($0.values) } ?? [])
        return tokens
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

struct AppConfigTextRecord: Codable {
    var title: String?
    var content: String?
    var updatedAt: Timestamp?
}

struct FAQItemRecord: Codable, Identifiable {
    @DocumentID var id: String?
    var question: String?
    var answer: String?
    var tags: [String]?
}

struct SupportItemRecord: Codable, Identifiable {
    @DocumentID var id: String?
    var title: String?
    var value: String?
    var type: String?
    var isActive: Bool?

    init(
        id: String? = nil,
        title: String? = nil,
        value: String? = nil,
        type: String? = nil,
        isActive: Bool? = nil
    ) {
        self.id = id
        self.title = title
        self.value = value
        self.type = type
        self.isActive = isActive
    }
}

enum NotificationSettingField: String, CaseIterable, Identifiable {
    case newFollowers
    case jokesPosts
    case liveStreams
    case datingActivity
    case eventReminders
    case appUpdates

    var id: String { rawValue }

    var title: String {
        switch self {
        case .newFollowers:
            return "New Followers"
        case .jokesPosts:
            return "New MindLoom Posts"
        case .liveStreams:
            return "Live Streams"
        case .datingActivity:
            return "Dating Activity"
        case .eventReminders:
            return "Event Reminders"
        case .appUpdates:
            return "App Updates"
        }
    }

    var description: String {
        switch self {
        case .newFollowers:
            return "Be notified when someone starts following your profile."
        case .jokesPosts:
            return "Get alerts when creators you follow post new MindLoom content."
        case .liveStreams:
            return "Get notified when users you follow go live."
        case .datingActivity:
            return "Likes, matches and comments on Dating Loop, plus Blind Date invites."
        case .eventReminders:
            return "Stay updated on upcoming events you joined."
        case .appUpdates:
            return "Receive app improvement and feature release announcements."
        }
    }
}

struct NotificationSettingsRecord {
    var newFollowers: Bool = true
    var jokesPosts: Bool = true
    var liveStreams: Bool = true
    var datingActivity: Bool = true
    var eventReminders: Bool = true
    var appUpdates: Bool = false

    func value(for field: NotificationSettingField) -> Bool {
        switch field {
        case .newFollowers:
            return newFollowers
        case .jokesPosts:
            return jokesPosts
        case .liveStreams:
            return liveStreams
        case .datingActivity:
            return datingActivity
        case .eventReminders:
            return eventReminders
        case .appUpdates:
            return appUpdates
        }
    }

    mutating func set(_ field: NotificationSettingField, enabled: Bool) {
        switch field {
        case .newFollowers:
            newFollowers = enabled
        case .jokesPosts:
            jokesPosts = enabled
        case .liveStreams:
            liveStreams = enabled
        case .datingActivity:
            datingActivity = enabled
        case .eventReminders:
            eventReminders = enabled
        case .appUpdates:
            appUpdates = enabled
        }
    }
}

struct CommunityAlertRecord: Identifiable {
    let id: String
    let title: String
    let description: String
    let source: String
    let imageUrl: String?
    let timestamp: Date
    let notificationType: String?
    let referenceId: String?
    let actorId: String?
    let liveSessionId: String?

    init(
        id: String,
        title: String,
        description: String,
        source: String,
        imageUrl: String?,
        timestamp: Date,
        notificationType: String? = nil,
        referenceId: String? = nil,
        actorId: String? = nil,
        liveSessionId: String? = nil
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.source = source
        self.imageUrl = imageUrl
        self.timestamp = timestamp
        self.notificationType = notificationType
        self.referenceId = referenceId
        self.actorId = actorId
        self.liveSessionId = liveSessionId
    }

    var routesToLiveSession: Bool {
        let type = (notificationType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if type == "livestream" { return true }
        if source == "live", let liveSessionId, !liveSessionId.isEmpty { return true }
        return false
    }
}

struct UserNotificationRecord: Identifiable {
    let id: String
    let type: String
    let title: String
    let body: String
    let actorId: String?
    let referenceId: String?
    let isRead: Bool
    let createdAt: Date?

    var routesToLiveSession: Bool {
        let normalized = type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized == "livestream"
    }

    var routesToDatingHub: Bool {
        DatingPushRoute.isDatingType(type)
    }
}

enum DatingGender: String, CaseIterable, Identifiable {
    case male = "MALE"
    case female = "FEMALE"
    case other = "OTHER"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .male:
            return "Male"
        case .female:
            return "Female"
        case .other:
            return "Other"
        }
    }
}

enum DatingLookingFor: String, CaseIterable, Identifiable {
    case men = "MEN"
    case women = "WOMEN"
    case everyone = "EVERYONE"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .men:
            return "Men"
        case .women:
            return "Women"
        case .everyone:
            return "Everyone"
        }
    }
}

enum BlindDateUserStatusRecord: String {
    case notJoined = "NotJoined"
    case active = "Active"
    case matched = "Matched"
    case awaitingPayment = "AwaitingPayment"
    case expired = "Expired"
}

struct DatingProfileRecord: Identifiable {
    let id: String
    let uid: String
    let name: String
    let bio: String
    let gender: String
    let lookingFor: String
    let phone: String
    let country: String
    let imageUrls: [String]
    let createdAt: Date?
    var age: Int? = nil
    var relationshipGoal: String = ""
    var interests: [String] = []
    var prompts: [DatingPrompt] = []
    var jobTitle: String = ""
    var school: String = ""
    /// Only populated for the signed-in user's own profile (stored in dating_private).
    var privateBirthDate: Date? = nil

    func withPrivateDetails(phone privatePhone: String, birthDate: Date?) -> DatingProfileRecord {
        var copy = DatingProfileRecord(
            id: id,
            uid: uid,
            name: name,
            bio: bio,
            gender: gender,
            lookingFor: lookingFor,
            phone: privatePhone,
            country: country,
            imageUrls: imageUrls,
            createdAt: createdAt,
            age: age,
            relationshipGoal: relationshipGoal,
            interests: interests,
            prompts: prompts,
            jobTitle: jobTitle,
            school: school
        )
        copy.privateBirthDate = birthDate
        return copy
    }
}

struct DatingPrompt: Hashable, Identifiable {
    var question: String
    var answer: String

    var id: String { question }
}

struct BlindDateProfileRecord: Identifiable {
    let id: String
    let userId: String
    let name: String
    let gender: String
    let lookingFor: String
    let profilePictureUrl: String
    let media: [String]
    let bio: String
    let postedAt: Date?
    let status: String
}

enum BlindDateInviteDirectionRecord: String {
    case received = "RECEIVED"
    case sent = "SENT"
}

struct BlindDateInvitationRecord: Identifiable {
    let id: String
    let senderId: String
    let senderName: String
    let senderProfilePictureUrl: String
    let recipientId: String
    let recipientName: String
    let recipientProfilePictureUrl: String
    let status: String
    let sentAt: Date?
    let updatedAt: Date?
    let respondedAt: Date?
    let matchedChatId: String?
}

struct BlindDateTimelineItemRecord: Identifiable {
    let id: String
    let direction: BlindDateInviteDirectionRecord
    let otherUserId: String
    let otherUserName: String
    let status: String
    let sentAt: Date?
    let updatedAt: Date?
}

struct OwnerRevenueSummaryRecord {
    let totalCollected: Double
    let balance: Double
    let stripeForexEarnings: Double
    let stripeTransactionOwnerFees: Double
    let mobileMoneyHiddenFee: Double
    let remittanceTopUpRevenue: Double
    let walletExternalCurrencyChangeFee: Double
    let blindDateFees: Double
    let eventTicketOwnerFee: Double
    let agentAuthorizationFees: Double
    let agentCashoutOwnerShare: Double
    let agentCashoutAgentShareMirrored: Double
    /// Matches `recordPlatformRevenue` field `marketplacePlatinumFee` on `system/platform_revenue`.
    let marketplacePlatinumFee: Double
    /// Matches `recordPlatformRevenue` field `garageSaleFee`.
    let garageSaleFee: Double
    let otherIncome: Double
    let stripeProcessorRevenue: Double
    let afriexProcessorRevenue: Double
    let dahabshiilProcessorRevenue: Double
    let otherProcessorRevenue: Double
    let transactionCount: Int
    let lastUpdate: Date?
}

struct OwnerRevenueTransactionRecord: Identifiable {
    let id: String
    let source: String
    let amount: Double
    let note: String?
    let createdAt: Date?
    let relatedUserId: String?
    let processor: String?
    let provider: String?
    let settlementCategory: String?
}

struct OwnerAfriexBusinessWalletBalanceEntry: Identifiable {
    var id: String { currency }
    let currency: String
    let amount: Double?
}

struct OwnerAfriexBusinessWalletMirrorRecord {
    let provider: String
    let liveMode: String
    let endCustomerCustody: Bool
    let isSandbox: Bool
    let apiBaseUrl: String
    let inScopeCountryCode: String
    let inScopeChannel: String
    let inScopeCurrency: String
    let balances: [OwnerAfriexBusinessWalletBalanceEntry]
    let lastSyncedAt: Date?
    let lastSyncStatus: String
    let lastSyncMessage: String?
    let lastTopUpAt: Date?
    let lastTopUpAmount: Double?
    let lastTopUpCurrency: String?
}

struct OwnerStripeSettlementBalanceEntry: Identifiable {
    var id: String { currency }
    let currency: String
    let amount: Double
}

struct OwnerStripePlatformSettlementMirrorRecord {
    let provider: String
    let livemode: Bool
    let endCustomerCustody: Bool
    let available: [OwnerStripeSettlementBalanceEntry]
    let pending: [OwnerStripeSettlementBalanceEntry]
    let lastSyncedAt: Date?
    let lastSyncStatus: String
    let lastSyncMessage: String?
}

struct AdminPayoutRequestRecord: Identifiable {
    let id: String
    let requesterId: String
    let requesterName: String
    let amount: Double
    let currency: String
    let transferFeeAmount: Double?
    let transferFeeCurrency: String?
    let transferFeeProviderAmount: Double?
    let transferFeeTopUpAmount: Double?
    let transferFeeProviderUsd: Double?
    let transferFeeTopUpUsd: Double?
    let stripeTransactionOwnerFeeAmount: Double?
    let stripeTransactionOwnerFeeUsd: Double?
    let totalDebitAmount: Double?
    let totalDebitCurrency: String?
    let status: String
    let destinationLabel: String?
    let providerStatus: String?
    let processor: String?
    let processorMode: String?
    let settlementProvider: String?
    let settlementCategory: String?
    let afriexPreferredPayoutRoute: String?
    let providerChannel: String?
    let afriexSelectionRequired: Bool
    let detailMessage: String?
    let refundProcessed: Bool
    let refundSkipped: Bool
    let refundActionRequired: Bool
    let refundAmount: Double
    let refundSkipReason: String?
    let walletCreditSkipped: Bool
    let walletCreditSkipReason: String?
    let providerAttentionRequired: Bool
    let providerAttentionMessage: String?
    let providerPendingAgeMinutes: Int?
    let createdAt: Date?
}

struct AdminDepositRequestRecord: Identifiable {
    let id: String
    let requesterId: String
    let requesterName: String
    let paymentMethodId: String
    let methodType: String
    let sourceLabel: String?
    let amount: Double
    let currency: String
    let status: String
    let walletCredited: Bool
    let detailMessage: String?
    let createdAt: Date?
    let processedAt: Date?
}

struct SupportUserSummaryRecord: Identifiable {
    let id: String
    let username: String
    let email: String
    let phone: String
    let role: String
    let walletBalance: Double
    let walletCurrency: String
}

struct StaffDirectoryUserRecord: Identifiable {
    let id: String
    let username: String
    let email: String
    let phone: String
    let staffRole: String
    let currentRole: String
    let profileStatus: String
    let staffOnboardingStatus: String
    let supportAccess: Bool
    let staffAccessScope: String
    let walletBalance: Double
    let walletCurrency: String
    let canManage: Bool
}

struct SupportComplaintRecord: Identifiable {
    let id: String
    let reason: String
    let eventName: String?
    let reportedEmail: String?
    let reporterDisplayName: String?
    let timestamp: Date?
}

struct SupportAccountTransactionRecord: Identifiable {
    let id: String
    let title: String
    let amount: Double
    let type: String
    let status: String
    let source: String?
    let note: String?
    let timestamp: Date?
}

struct SupportAccountDetailsRecord {
    let userId: String
    let username: String
    let email: String
    let phone: String
    let role: String
    let walletBalance: Double
    let walletCurrency: String
    let payoutsEnabled: Bool
    let chargesEnabled: Bool
    let detailsSubmitted: Bool
    let complaints: [SupportComplaintRecord]
    let transactions: [SupportAccountTransactionRecord]
}

struct OwnerUserReportRecord: Identifiable {
    let id: String
    let sourceCollection: String
    let reportedUserName: String
    let reportedUserEmail: String?
    let eventName: String?
    let reason: String
    let reportingUserDisplayName: String?
    let reportingUserId: String?
    let timestamp: Date?
}

struct OwnerKYCRecord: Identifiable {
    let id: String
    let name: String
    let email: String
    let role: String
    let emailVerified: Bool
    let profileStatus: String
    let updatedAt: Date?
}

struct OwnerFeeSettingsRecord {
    static let remittanceBankCountries = [
        "Nigeria",
        "Ghana",
        "Kenya",
        "South Africa",
        "Egypt"
    ]

    static let remittanceMobileMoneyCountries = [
        "Ghana",
        "Kenya",
        "Rwanda",
        "Cameroon",
        "Cote d'Ivoire",
        "Senegal",
        "Gambia",
        "Guinea",
        "Madagascar",
        "Malawi",
        "Mozambique",
        "Sierra Leone",
        "Tanzania",
        "Uganda",
        "Zambia",
        "Botswana",
        "Benin",
        "Republic of the Congo",
        "Ethiopia"
    ]

    static let defaultRemittanceBankFeesByCountry: [String: Double] = [
        "Nigeria": 0.20,
        "Ghana": 1.40,
        "Kenya": 0.25,
        "South Africa": 1.20,
        "Egypt": 1.60
    ]

    static let defaultRemittanceMobileMoneyFeesByCountry: [String: Double] = [
        "Ghana": 0.70,
        "Kenya": 0.75,
        "Rwanda": 0.15,
        "Cameroon": 1.63,
        "Cote d'Ivoire": 1.20,
        "Senegal": 1.20,
        "Gambia": 1.20,
        "Guinea": 1.80,
        "Madagascar": 1.95,
        "Malawi": 1.35,
        "Mozambique": 1.65,
        "Sierra Leone": 1.20,
        "Tanzania": 1.80,
        "Uganda": 0.75,
        "Zambia": 1.65,
        "Botswana": 1.50,
        "Benin": 1.80,
        "Republic of the Congo": 1.80,
        "Ethiopia": 1.20
    ]

    static let defaultRemittanceBankFxMarginsByCountry: [String: Double] = [:]
    static let defaultRemittanceMobileMoneyFxMarginsByCountry: [String: Double] = [:]
    static let defaultRemittanceBankTopUpByCountry: [String: Double] = [:]
    static let defaultRemittanceMobileMoneyTopUpByCountry: [String: Double] = [:]

    let blindDateFeeUsd: Double
    let agentAuthorizationFeeUsd: Double
    let adPostFeeUsd: Double
    let forexProfitMargin: Double
    let stripeForexDepositProfitMargin: Double
    /// Card-funded Send Money transaction fee, separate from all FX margins (0–1).
    let stripeTransactionOwnerFeeRate: Double
    let mobileMoneyHiddenFeeRate: Double
    let remittanceDefaultBankFeeUsd: Double
    let remittanceDefaultMobileMoneyFeeUsd: Double
    let remittanceDefaultSwiftProviderFeeUsd: Double
    /// Provider cost for USD SWIFT payouts (0.0025 = 0.25%), never platform revenue.
    let remittanceSwiftProviderFeeRate: Double
    let remittanceDefaultBankTopUpUsd: Double
    let remittanceDefaultMobileMoneyTopUpUsd: Double
    let remittanceDefaultSwiftTopUpUsd: Double
    let remittanceSwiftTopUpRate: Double
    let remittanceSwiftFxMargin: Double
    let remittanceBankFeesByCountry: [String: Double]
    let remittanceMobileMoneyFeesByCountry: [String: Double]
    let remittanceBankTopUpByCountry: [String: Double]
    let remittanceMobileMoneyTopUpByCountry: [String: Double]
    let remittanceBankFxMarginsByCountry: [String: Double]
    let remittanceMobileMoneyFxMarginsByCountry: [String: Double]
    let eventTicketOwnerFeeRate: Double
    let marketplacePlatinumFeeRate: Double
    let garageSaleFeeRate: Double
    let agentCashoutAgentShareRate: Double
    let agentCashoutOwnerShareRate: Double
    /// Wallet → external payout when payout currency ≠ wallet currency (0–1).
    let walletExternalCurrencyChangeFeeRate: Double
    let missingFieldKeys: [String]

    init(
        blindDateFeeUsd: Double,
        agentAuthorizationFeeUsd: Double,
        adPostFeeUsd: Double,
        forexProfitMargin: Double,
        stripeForexDepositProfitMargin: Double,
        stripeTransactionOwnerFeeRate: Double,
        mobileMoneyHiddenFeeRate: Double,
        remittanceDefaultBankFeeUsd: Double,
        remittanceDefaultMobileMoneyFeeUsd: Double,
        remittanceDefaultSwiftProviderFeeUsd: Double,
        remittanceSwiftProviderFeeRate: Double,
        remittanceDefaultBankTopUpUsd: Double,
        remittanceDefaultMobileMoneyTopUpUsd: Double,
        remittanceDefaultSwiftTopUpUsd: Double,
        remittanceSwiftTopUpRate: Double,
        remittanceSwiftFxMargin: Double,
        remittanceBankFeesByCountry: [String: Double],
        remittanceMobileMoneyFeesByCountry: [String: Double],
        remittanceBankTopUpByCountry: [String: Double],
        remittanceMobileMoneyTopUpByCountry: [String: Double],
        remittanceBankFxMarginsByCountry: [String: Double],
        remittanceMobileMoneyFxMarginsByCountry: [String: Double],
        eventTicketOwnerFeeRate: Double,
        marketplacePlatinumFeeRate: Double,
        garageSaleFeeRate: Double,
        agentCashoutAgentShareRate: Double,
        agentCashoutOwnerShareRate: Double,
        walletExternalCurrencyChangeFeeRate: Double,
        missingFieldKeys: [String] = []
    ) {
        self.blindDateFeeUsd = blindDateFeeUsd
        self.agentAuthorizationFeeUsd = agentAuthorizationFeeUsd
        self.adPostFeeUsd = adPostFeeUsd
        self.forexProfitMargin = forexProfitMargin
        self.stripeForexDepositProfitMargin = stripeForexDepositProfitMargin
        self.stripeTransactionOwnerFeeRate = stripeTransactionOwnerFeeRate
        self.mobileMoneyHiddenFeeRate = mobileMoneyHiddenFeeRate
        self.remittanceDefaultBankFeeUsd = remittanceDefaultBankFeeUsd
        self.remittanceDefaultMobileMoneyFeeUsd = remittanceDefaultMobileMoneyFeeUsd
        self.remittanceDefaultSwiftProviderFeeUsd = remittanceDefaultSwiftProviderFeeUsd
        self.remittanceSwiftProviderFeeRate = remittanceSwiftProviderFeeRate
        self.remittanceDefaultBankTopUpUsd = remittanceDefaultBankTopUpUsd
        self.remittanceDefaultMobileMoneyTopUpUsd = remittanceDefaultMobileMoneyTopUpUsd
        self.remittanceDefaultSwiftTopUpUsd = remittanceDefaultSwiftTopUpUsd
        self.remittanceSwiftTopUpRate = remittanceSwiftTopUpRate
        self.remittanceSwiftFxMargin = remittanceSwiftFxMargin
        self.remittanceBankFeesByCountry = remittanceBankFeesByCountry
        self.remittanceMobileMoneyFeesByCountry = remittanceMobileMoneyFeesByCountry
        self.remittanceBankTopUpByCountry = remittanceBankTopUpByCountry
        self.remittanceMobileMoneyTopUpByCountry = remittanceMobileMoneyTopUpByCountry
        self.remittanceBankFxMarginsByCountry = remittanceBankFxMarginsByCountry
        self.remittanceMobileMoneyFxMarginsByCountry = remittanceMobileMoneyFxMarginsByCountry
        self.eventTicketOwnerFeeRate = eventTicketOwnerFeeRate
        self.marketplacePlatinumFeeRate = marketplacePlatinumFeeRate
        self.garageSaleFeeRate = garageSaleFeeRate
        self.agentCashoutAgentShareRate = agentCashoutAgentShareRate
        self.agentCashoutOwnerShareRate = agentCashoutOwnerShareRate
        self.walletExternalCurrencyChangeFeeRate = walletExternalCurrencyChangeFeeRate
        self.missingFieldKeys = missingFieldKeys
    }
}

struct OwnerSystemConfigRecord {
    let maintenanceMode: Bool
    let allowNewSignups: Bool
    let enableBlindDate: Bool
    let enableLiveStreams: Bool
    let maxUploadMb: Int
}

struct MindLoomPostRecord: Codable, Identifiable {
    /// Plain document id (not `@DocumentID`). Populated from `QueryDocumentSnapshot.documentID` after decode
    /// so reads never touch Firestore's DocumentID wrapper, which can fault with EXC_BAD_ACCESS once the
    /// snapshot is gone (e.g. MindLoom fullscreen → `postComment` reading `post.id`).
    var id: String?
    var authorId: String?
    var authorName: String?
    var authorProfileUrl: String?
    var text: String?
    var mediaUrl: String?
    var mediaType: String?
    var likes: [String]?
    var commentsCount: Int?
    var sourceType: String?
    var sourceLiveSessionId: String?
    var sourceLiveHostId: String?
    var sourceReplayVisibility: String?
    var sourceLiveShareUrl: String?
    var timestamp: Timestamp?
}

struct MindLoomCommentRecord: Codable, Identifiable {
    /// Plain document id (not `@DocumentID`) for the same reason as `MindLoomPostRecord.id`:
    /// comment rows outlive the originating Firestore snapshot inside the fullscreen comments sheet.
    var id: String?
    var authorId: String?
    var authorName: String?
    var authorProfileUrl: String?
    var text: String?
    var isOwnerResponse: Bool?
    var timestamp: Timestamp?
}

struct MindLoomProfileSummary {
    let authorId: String
    let authorName: String
    let authorEmail: String
    let authorProfileUrl: String?
    let followersCount: Int
    let followingCount: Int
    let likesCount: Int
}

struct MindLoomCreatorSearchResult: Identifiable, Hashable {
    let uid: String
    let name: String
    let username: String
    let profileImageUrl: String?

    var id: String { uid }

    var displayHandle: String {
        let cleanUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanUsername.isEmpty {
            return cleanUsername.hasPrefix("@") ? cleanUsername : "@\(cleanUsername)"
        }
        let slug = name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "_")
        return slug.isEmpty ? "creator" : "@\(slug)"
    }
}

extension MindLoomPostRecord {
    var isLiveReplayPost: Bool {
        let normalizedType = (sourceType ?? mediaType ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        let sessionId = (sourceLiveSessionId ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return normalizedType == "LIVE_REPLAY" && !sessionId.isEmpty
    }

    var isLiveSessionPost: Bool {
        let normalizedType = (sourceType ?? mediaType ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        let sessionId = (sourceLiveSessionId ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return normalizedType == "LIVE_SESSION" && !sessionId.isEmpty
    }

    var liveSessionPostId: String? {
        let sessionId = (sourceLiveSessionId ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return sessionId.isEmpty ? nil : sessionId
    }

    var liveReplaySessionId: String? {
        let sessionId = (sourceLiveSessionId ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return sessionId.isEmpty ? nil : sessionId
    }

    /// Broadcast title without the "Live now:" / "Replay:" prefix the post text was written with.
    var liveBroadcastTitle: String {
        var title = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["Live now:", "Replay:"] where title.lowercased().hasPrefix(prefix.lowercased()) {
            title = String(title.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return title
    }

    var liveShareLink: URL? {
        guard isLiveSessionPost || isLiveReplayPost else { return nil }
        let raw = (sourceLiveShareUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw), url.scheme == "https" else { return nil }
        return url
    }

    /// Stable identity for MindLoom lists even when Firestore document ids are temporarily unavailable.
    var mindLoomStableRowId: String {
        if let id, !id.isEmpty { return id }
        let author = authorId ?? ""
        let media = String((mediaUrl ?? "").prefix(64))
        let sec = timestamp?.seconds ?? 0
        let nano = timestamp?.nanoseconds ?? 0
        return "\(author)|\(media)|\(sec)_\(nano)"
    }
}

/// Plain `id` (not `@DocumentID`) so we can construct rows from snapshot listeners and flexible numeric fields.
struct MarketplaceItemRecord: Codable, Identifiable {
    var id: String?
    var title: String?
    var description: String?
    var price: Double?
    var category: String?
    var sellerName: String?
    var sellerId: String?
    var sellerPhone: String?
    var imageUrls: [String]?
    var media: [GarageSaleMediaRecord]?
    var locationName: String?
    var countryCode: String?
    var latitude: Double?
    var longitude: Double?
    var status: String?
    var timestamp: Timestamp?
    var condition: String?
    var buyerId: String?
    var soldAt: Timestamp?

    init(
        id: String?,
        title: String?,
        description: String?,
        price: Double?,
        category: String?,
        sellerName: String?,
        sellerId: String?,
        sellerPhone: String?,
        imageUrls: [String]?,
        media: [GarageSaleMediaRecord]?,
        locationName: String?,
        countryCode: String?,
        latitude: Double?,
        longitude: Double?,
        status: String?,
        timestamp: Timestamp?,
        condition: String? = nil,
        buyerId: String? = nil,
        soldAt: Timestamp? = nil
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.price = price
        self.category = category
        self.sellerName = sellerName
        self.sellerId = sellerId
        self.sellerPhone = sellerPhone
        self.imageUrls = imageUrls
        self.media = media
        self.locationName = locationName
        self.countryCode = countryCode
        self.latitude = latitude
        self.longitude = longitude
        self.status = status
        self.timestamp = timestamp
        self.condition = condition
        self.buyerId = buyerId
        self.soldAt = soldAt
    }

    var isSold: Bool { (status ?? "").uppercased() == "SOLD" }

    /// Must match the `status` + `timestamp` composite index on `marketplace_items`.
    static let openStatuses = ["AVAILABLE", "ACTIVE", "OPEN"]

    /// Must match `MARKETPLACE_LISTING_MAX_AGE_DAYS` in Cloud Functions, which deletes older unsold listings.
    static let maxListingAgeDays = 60

    /// Nil while the server timestamp is still pending.
    var expiresAt: Date? {
        guard let timestamp else { return nil }
        let posted = Date(timeIntervalSince1970: TimeInterval(timestamp.seconds))
        return posted.addingTimeInterval(TimeInterval(Self.maxListingAgeDays) * 86_400)
    }

    var isExpired: Bool {
        guard let expiresAt else { return false }
        return expiresAt <= Date()
    }

    /// Whole days left before the listing is removed; 0 on its last day.
    var daysUntilExpiry: Int? {
        guard let expiresAt else { return nil }
        return max(0, Int(expiresAt.timeIntervalSinceNow / 86_400))
    }

    /// Stable identity for Marketplace rows even when Firestore document ids are briefly unavailable.
    var marketplaceStableRowId: String {
        if let id, !id.isEmpty { return id }
        let seller = sellerId ?? sellerName ?? ""
        let headline = title ?? description ?? ""
        let sec = timestamp?.seconds ?? 0
        let nano = timestamp?.nanoseconds ?? 0
        return "\(seller)|\(headline.prefix(64))|\(sec)_\(nano)"
    }

    /// Client-side visibility filter aligned with Android marketplace listener.
    static func makeFromFirestoreDocument(_ doc: QueryDocumentSnapshot) -> MarketplaceItemRecord? {
        make(id: doc.documentID, data: doc.data())
    }

    /// `includeSold` keeps sold listings for purchase and sales history; deleted listings are always dropped.
    static func make(id: String, data: [String: Any], includeSold: Bool = false) -> MarketplaceItemRecord? {
        let isDeleted = (data["isDeleted"] as? Bool) ?? false
        guard !isDeleted else { return nil }
        let status = (data["status"] as? String)?.uppercased() ?? "AVAILABLE"
        let isOpen = status == "AVAILABLE" || status == "ACTIVE" || status == "OPEN"
        guard isOpen || (includeSold && status == "SOLD") else { return nil }

        let normalizedMedia = marketplaceMediaRows(from: data)
        let normalizedImageUrls = (data["imageUrls"] as? [String]) ?? normalizedMedia.compactMap { media in
            let type = (media.type ?? "image").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard type == "image" else { return nil }
            let url = (media.url ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return url.isEmpty ? nil : url
        }

        let record = MarketplaceItemRecord(
            id: id,
            title: data["title"] as? String,
            description: data["description"] as? String,
            price: Self.parseFirestoreNumeric(data["price"]),
            category: data["category"] as? String,
            sellerName: data["sellerName"] as? String,
            sellerId: data["sellerId"] as? String,
            sellerPhone: data["sellerPhone"] as? String,
            imageUrls: normalizedImageUrls,
            media: normalizedMedia.isEmpty ? nil : normalizedMedia,
            locationName: data["locationName"] as? String,
            countryCode: data["countryCode"] as? String,
            latitude: Self.parseFirestoreNumeric(data["latitude"]),
            longitude: Self.parseFirestoreNumeric(data["longitude"]),
            status: data["status"] as? String,
            timestamp: data["timestamp"] as? Timestamp,
            condition: data["condition"] as? String,
            buyerId: data["buyerId"] as? String,
            soldAt: data["soldAt"] as? Timestamp
        )
        // The cleanup job runs every few hours; hide expired listings in the meantime.
        if isOpen && record.isExpired { return nil }
        return record
    }

    private static func marketplaceMediaRows(from data: [String: Any]) -> [GarageSaleMediaRecord] {
        var rows: [GarageSaleMediaRecord] = []
        if let arr = data["media"] as? [[String: Any]] {
            for item in arr {
                let rawURL = (item["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !rawURL.isEmpty else { continue }
                let type = ((item["type"] as? String) ?? "image").trimmingCharacters(in: .whitespacesAndNewlines)
                let name = ((item["name"] as? String) ?? "Attachment").trimmingCharacters(in: .whitespacesAndNewlines)
                rows.append(
                    GarageSaleMediaRecord(
                        url: rawURL,
                        type: type.isEmpty ? "image" : type,
                        name: name.isEmpty ? "Attachment" : name
                    )
                )
            }
        }

        if rows.isEmpty, let legacyUrls = data["imageUrls"] as? [String] {
            rows = legacyUrls.enumerated().compactMap { idx, raw in
                let url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !url.isEmpty else { return nil }
                return GarageSaleMediaRecord(url: url, type: "image", name: "Image \(idx + 1)")
            }
        }

        return rows
    }

    /// Firestore may store numbers as Double, Int, Int64, or `NSNumber`.
    static func parseFirestoreNumeric(_ value: Any?) -> Double? {
        switch value {
        case let d as Double:
            return d
        case let f as Float:
            return Double(f)
        case let i as Int:
            return Double(i)
        case let i as Int64:
            return Double(i)
        case let n as NSNumber:
            return n.doubleValue
        default:
            return nil
        }
    }
}

/// Customer-safe commerce pricing returned by a callable; it excludes provider costs and owner margins.
struct SponsoredHubPublicFees: Equatable {
    /// Wallet debit for publishing a sponsored ad (`adPostFeeUsd`, legacy `sponsoredAdFeeUsd`).
    var sponsoredAdListingFeeUsd: Double
    /// Buyer garage-sale checkout platform share (`garageSaleFeeRate`, 0–1).
    var garageSalePlatformFeeRate: Double
    /// Marketplace checkout platform share (`marketplacePlatinumFeeRate`, 0–1).
    var marketplacePlatinumFeeRate: Double
}

struct AdvertisementRecord: Codable, Identifiable {
    @DocumentID var id: String?
    var title: String?
    var description: String?
    var sponsor: String?
    var ownerPhone: String?
    var mediaUrls: [String]?
    var media: [GarageSaleMediaRecord]?
    var targetUrl: String?
    var ownerId: String?
    var timestamp: Timestamp?
    var status: String?
    var paymentStatus: String?
    var providerRoutingMessage: String?
    var isDeleted: Bool?
    /// Bulletin board fields; nil on legacy sponsored ads.
    var adType: String?
    var documentState: String?
    var locationName: String?
    var happenedAt: Timestamp?
    var timeNote: String?
    var contactMethods: [String]?
    var durationDays: Int?
    var expiresAt: Timestamp?
    var resolvedAt: Timestamp?
}

struct GarageSaleMediaRecord: Codable {
    var url: String?
    var type: String?
    var name: String?
}

enum CommunityAttachmentType: String, CaseIterable, Identifiable {
    case image
    case video
    case document

    var id: String { rawValue }

    var storageType: String { rawValue }

    var contentType: String {
        switch self {
        case .image:
            return "image/jpeg"
        case .video:
            return "video/mp4"
        case .document:
            return "application/pdf"
        }
    }
}

struct CommunityAttachmentDraft: Identifiable, Equatable {
    let id: UUID
    let type: CommunityAttachmentType
    let data: Data
    let fileName: String
    let contentType: String
    /// When set, `CommunityRepository` uploads with Storage `putFile(from:)` instead of loading `data` into memory.
    let uploadSourceFileURL: URL?

    init(
        id: UUID = UUID(),
        type: CommunityAttachmentType,
        data: Data,
        fileName: String,
        contentType: String? = nil,
        uploadSourceFileURL: URL? = nil
    ) {
        self.id = id
        self.type = type
        self.data = data
        self.fileName = fileName
        self.contentType = contentType ?? type.contentType
        self.uploadSourceFileURL = uploadSourceFileURL
    }

    /// Copies a picked video file into the app temp directory for a streaming `putFile` upload (avoids holding large `Data` in RAM).
    static func makeVideoDraftForFileUpload(
        copyingFrom pickedFileURL: URL,
        logicalFileName: String
    ) throws -> CommunityAttachmentDraft {
        let rawExt = pickedFileURL.pathExtension.lowercased()
        let normalizedExt = rawExt.isEmpty ? "mov" : rawExt
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("video_upload_\(UUID().uuidString).\(normalizedExt)")
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        let accessing = pickedFileURL.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                pickedFileURL.stopAccessingSecurityScopedResource()
            }
        }
        try FileManager.default.copyItem(at: pickedFileURL, to: dest)

        let mime: String
        switch normalizedExt {
        case "mov", "qt":
            mime = "video/quicktime"
        case "m4v":
            mime = "video/x-m4v"
        case "mp4":
            mime = "video/mp4"
        default:
            mime = "video/mp4"
        }

        return CommunityAttachmentDraft(
            type: .video,
            data: Data(),
            fileName: logicalFileName,
            contentType: mime,
            uploadSourceFileURL: dest
        )
    }
}

struct GarageSaleRecord: Codable, Identifiable {
    @DocumentID var id: String?
    var title: String?
    var description: String?
    var shopName: String?
    var contactName: String?
    var contactPhone: String?
    var contactEmail: String?
    var address: String?
    var city: String?
    var state: String?
    var postalCode: String?
    var latitude: Double?
    var longitude: Double?
    var media: [GarageSaleMediaRecord]?
    var ownerId: String?
    var timestamp: Timestamp?
    var saleType: String?
    /// First day at opening time; `endsAt` is the last day at closing time.
    var startsAt: Timestamp?
    var endsAt: Timestamp?
    var categories: [String]?
    var paymentOptions: [String]?
    var notes: String?
    var status: String?
    var isDeleted: Bool?
    var updatedAt: Timestamp?
}

struct GarageShopProfileRecord: Codable, Identifiable {
    @DocumentID var id: String?
    var ownerId: String?
    var shopName: String?
    var isOpen: Bool?
    var updatedAt: Timestamp?

    var resolvedOwnerId: String {
        (ownerId ?? id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var resolvedIsOpen: Bool {
        isOpen ?? true
    }
}

struct GarageSalePaymentRecord: Codable, Identifiable {
    @DocumentID var id: String?
    var buyerId: String?
    var sellerId: String?
    var garageSaleId: String?
    var amount: Double?
    var status: String?
    var timestamp: Timestamp?
}

struct GalleryUploadRecord: Codable, Identifiable {
    @DocumentID var id: String?
    var name: String?
    var imageUrl: String?
    var imagePathInStorage: String?
    var uploaderId: String?
    var uploaderName: String?
    var eventId: String?
    var timestamp: Timestamp?
}

struct BeneficiaryRecord: Codable, Identifiable {
    @DocumentID var id: String?
    var name: String?
    var country: String?
    var network: String?
    var phone: String?
    var accountNumber: String? = nil
    var bankName: String? = nil
    var institutionName: String? = nil
    var providerInstitutionName: String? = nil
    var currency: String? = nil
    var accountLast4: String?
    var type: String?
    var verificationStatus: String?
    var verificationId: String? = nil
    var afriexCustomerId: String? = nil
    var providerCustomerId: String? = nil
    var mobileMoneyProviderCustomerId: String? = nil
    var afriexDestinationPaymentMethodId: String? = nil
    var providerDestinationPaymentMethodId: String? = nil
    var destinationId: String? = nil
    var providerChannel: String? = nil
    var afriexProviderChannel: String? = nil
    var institutionCode: String? = nil
    var providerInstitutionCode: String? = nil
    var afriexInstitutionCode: String? = nil
    var mobileMoneyInstitutionCode: String? = nil
    var recipientEmail: String? = nil
    var recipientAddress: String? = nil
    var institutionAddress: String? = nil
    var correspondentBankName: String? = nil
    var correspondentBankAccountNumber: String? = nil
    var transactionInvoice: String? = nil
    var swiftBic: String? = nil
    /// A route is usable only after the payment partner validates the account
    /// or number; an unavailable resolver must not look verified in the UI.
    var accountRouteVerified: Bool? = nil
    var providerRouteValidation: String? = nil
    /// Server `isVerified` flag written by Functions after a successful resolve.
    var isVerified: Bool? = nil

    /// Server-saved recipients carry provider-specific statuses such as
    /// `VERIFIED_AFRIEX_NAME_CONFIRMED`; only `UNVERIFIED` or empty means unconfirmed.
    /// Mirrors Android `MobileMoneyRouteReadiness` / backend `hasPendingMobileMoneyRoute`.
    /// Pending Afriex resolve must never look send-ready. Outage customer
    /// confirmation (`AFRIEX_RESOLVE_UNAVAILABLE_CUSTOMER_CONFIRMED`) stays sendable.
    var hasServerVerifiedStatus: Bool {
        let kind = (type ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if kind.contains("BANK") || kind.contains("SWIFT") {
            guard Self.isServerVerifiedStatus(verificationStatus) else { return false }
            // Android TransactScreen: bank/SWIFT quote/send need accountRouteVerified == true.
            // Missing (nil) must not look ready — same as mobile money.
            if accountRouteVerified != true { return false }
            return true
        }
        // Mobile money: align with Android isMobileMoneyRecipientReadyToSend.
        return isMobileMoneyRecipientReadyToSend
    }

    /// Ready for Quote / Send — same rules as Android `isMobileMoneyRecipientReadyToSend`
    /// and server `hasPendingMobileMoneyRoute` (both require route verified true).
    var isMobileMoneyRecipientReadyToSend: Bool {
        let kind = (type ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        // Bank/SWIFT readiness uses hasServerVerifiedStatus — never this helper.
        if kind.contains("BANK") || kind.contains("SWIFT") { return false }
        // Pending markers always block send, even if a legacy row set isVerified.
        if isProviderRouteVerificationPending { return false }
        // Android/server: missing or false accountRouteVerified is not sendable.
        if accountRouteVerified != true { return false }
        // Prefer the verificationStatus token. A leftover isVerified=true after an
        // edit that cleared status to UNVERIFIED must not look sendable.
        if Self.isServerVerifiedStatus(verificationStatus) { return true }
        let status = (verificationStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if status.isEmpty { return isVerified == true }
        return false
    }

    /// True when the sender confirmed details while Afriex resolve was down
    /// (non-NG/GH). Still sendable; the number must be re-checked at TRANSFER.
    var isResolveOutageCustomerConfirmed: Bool {
        let routeValidation = (providerRouteValidation ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return routeValidation == "AFRIEX_RESOLVE_UNAVAILABLE_CUSTOMER_CONFIRMED"
    }

    /// Route-only corridors (no name enquiry) must re-resolve at send time.
    var isRouteOnlyMobileMoneyVerification: Bool {
        let routeValidation = (providerRouteValidation ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return routeValidation == "AFRIEX_NAME_LOOKUP_UNAVAILABLE"
    }

    /// Align with server `canReuseSavedMobileMoneyVerification`: only name-
    /// confirmed / AFRIEX_RESOLVED routes may skip live Afriex resolve at send.
    var canReuseSavedMobileMoneyVerificationAtSend: Bool {
        guard isMobileMoneyRecipientReadyToSend else { return false }
        if isResolveOutageCustomerConfirmed || isRouteOnlyMobileMoneyVerification { return false }
        let routeValidation = (providerRouteValidation ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let status = (verificationStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if status == "VERIFIED_AFRIEX_NAME_CONFIRMED" { return true }
        if routeValidation == "AFRIEX_RESOLVED" { return true }
        if status == "VERIFIED", routeValidation.isEmpty { return true }
        return false
    }

    /// A saved draft left pending while Afriex resolve was unavailable.
    /// Not safe to quote or send until Check again / refresh succeeds.
    var isProviderRouteVerificationPending: Bool {
        let kind = (type ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !kind.contains("BANK"), !kind.contains("SWIFT") else { return false }
        let status = (verificationStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let routeValidation = (providerRouteValidation ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        // Outage customer confirmation is verified+sendable only when the route
        // flag is also true (server sets both together).
        if routeValidation == "AFRIEX_RESOLVE_UNAVAILABLE_CUSTOMER_CONFIRMED" {
            return accountRouteVerified != true
        }
        if routeValidation == "AFRIEX_NAME_LOOKUP_UNAVAILABLE" ||
            routeValidation == "AFRIEX_RESOLVED" {
            return false
        }
        // Match server hasPendingMobileMoneyRoute / Android pending draft markers.
        // Broaden beyond exact strings so any PENDING_AFRIEX_* stays locked.
        if accountRouteVerified == false { return true }
        if status.hasPrefix("PENDING") || status.contains("PENDING_") { return true }
        if routeValidation.hasPrefix("PENDING") || routeValidation.contains("PENDING_") { return true }
        return false
    }

    static func isServerVerifiedStatus(_ rawStatus: String?) -> Bool {
        let status = (rawStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        // Pending Afriex resolve drafts are saved, never "verified" for Quote/Send.
        if status.hasPrefix("PENDING") || status.contains("PENDING_") {
            return false
        }
        return status == "VERIFIED"
            || status == "APPROVED"
            || status.hasPrefix("VERIFIED_")
            || status == "CUSTOMER_CONFIRMED_AFRIEX_BANK_INSTITUTION"
    }

    /// E.164 digits of a mobile money recipient; nil for bank and SWIFT recipients.
    /// Matches the backend's one-recipient-per-number key.
    var mobileMoneyPhoneDigits: String? {
        let kind = (type ?? "").uppercased()
        if kind.contains("BANK") || kind.contains("SWIFT") { return nil }
        if kind.isEmpty,
           bankName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
           accountNumber?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
            return nil
        }
        let digits = (phone ?? accountNumber ?? "").filter(\.isNumber)
        return digits.count >= 7 ? digits : nil
    }
}

struct WalletQuoteRecord {
    let rate: Double
    let recipientAmount: Double
    let sourceAmount: Double
    let sourceCurrency: String
    let targetCurrency: String
    let capturedAtMs: Int64?
    let corridorFeeAmount: Double?
    let corridorFeeCurrency: String?
    let corridorFeeLabel: String?
    let totalDebitAmount: Double?
    let totalDebitCurrency: String?
    let pricingDisclosure: String?
    /// Server quote identifier passed unchanged to initiateTransfer.
    let quoteId: String?
    let expiresAtMs: Int64?
    let transferFeeAmount: Double?
    let fundingFeeAmount: Double?
    /// Exact local amount the mobile money provider collects from the sender.
    let fundingCollectionAmount: Double?
    let fundingCollectionCurrency: String?

    static let maxLifetimeMs: Int64 = 15 * 60 * 1000

    init(
        rate: Double,
        recipientAmount: Double,
        sourceAmount: Double,
        sourceCurrency: String,
        targetCurrency: String,
        capturedAtMs: Int64? = nil,
        corridorFeeAmount: Double? = nil,
        corridorFeeCurrency: String? = nil,
        corridorFeeLabel: String? = nil,
        totalDebitAmount: Double? = nil,
        totalDebitCurrency: String? = nil,
        pricingDisclosure: String? = nil,
        quoteId: String? = nil,
        expiresAtMs: Int64? = nil,
        transferFeeAmount: Double? = nil,
        fundingFeeAmount: Double? = nil,
        fundingCollectionAmount: Double? = nil,
        fundingCollectionCurrency: String? = nil
    ) {
        self.quoteId = quoteId
        self.expiresAtMs = expiresAtMs
        self.transferFeeAmount = transferFeeAmount
        self.fundingFeeAmount = fundingFeeAmount
        self.fundingCollectionAmount = fundingCollectionAmount
        self.fundingCollectionCurrency = fundingCollectionCurrency
        self.rate = rate
        self.recipientAmount = recipientAmount
        self.sourceAmount = sourceAmount
        self.sourceCurrency = sourceCurrency
        self.targetCurrency = targetCurrency
        self.capturedAtMs = capturedAtMs
        self.corridorFeeAmount = corridorFeeAmount
        self.corridorFeeCurrency = corridorFeeCurrency
        self.corridorFeeLabel = corridorFeeLabel
        self.totalDebitAmount = totalDebitAmount
        self.totalDebitCurrency = totalDebitCurrency
        self.pricingDisclosure = pricingDisclosure
    }

    /// Server expiry when provided, capped at 15 minutes from capture.
    var effectiveExpiresAtMs: Int64? {
        let capped = capturedAtMs.map { $0 + Self.maxLifetimeMs }
        switch (expiresAtMs, capped) {
        case let (server?, cap?): return min(server, cap)
        case let (server?, nil): return server
        case let (nil, cap?): return cap
        default: return nil
        }
    }

    func isExpired(now: Date = Date()) -> Bool {
        guard let expiry = effectiveExpiresAtMs else { return true }
        return Int64(now.timeIntervalSince1970 * 1000) >= expiry
    }
}

struct AgentCashOutFeeRecord {
    let rate: Double
    let fee: Double
    let totalDebit: Double
}

struct AgentWithdrawalCodeRecord {
    let code: String
    let expiresAt: Date
    let fee: AgentCashOutFeeRecord
}

struct UserProfileRecord {
    let uid: String
    let email: String
    let name: String
    let username: String
    let phoneNumber: String
    let country: String
    let profileImageUrl: String?
    let role: String
    let isEmailVerified: Bool
}

// Firestore dictionaries with mixed values (wallet/settings style documents).
struct AnyCodable: Codable {
    let value: Any

    init(_ value: Any) {
        self.value = value
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let v = try? container.decode(String.self) { value = v; return }
        if let v = try? container.decode(Int.self) { value = v; return }
        if let v = try? container.decode(Double.self) { value = v; return }
        if let v = try? container.decode(Bool.self) { value = v; return }
        if let v = try? container.decode([String: AnyCodable].self) { value = v; return }
        if let v = try? container.decode([AnyCodable].self) { value = v; return }
        value = NSNull()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch value {
        case let v as String: try container.encode(v)
        case let v as Int: try container.encode(v)
        case let v as Double: try container.encode(v)
        case let v as Bool: try container.encode(v)
        case let v as [String: AnyCodable]: try container.encode(v)
        case let v as [AnyCodable]: try container.encode(v)
        default: try container.encodeNil()
        }
    }
}
