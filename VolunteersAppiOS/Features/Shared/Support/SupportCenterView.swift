import SwiftUI

struct SupportCenterView: View {
    @StateObject private var viewModel = SupportCenterViewModel()
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard

                if let status = viewModel.statusMessage, !status.isEmpty {
                    statusBanner(status)
                }

                if viewModel.isLoading && viewModel.items.isEmpty {
                    supportCard(tint: .blue) {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading support options...")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if viewModel.items.isEmpty {
                    supportCard(tint: .gray) {
                        Label("Support options are unavailable right now.", systemImage: "questionmark.circle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    VStack(spacing: 10) {
                        ForEach(viewModel.items) { item in
                            supportItemCard(item)
                        }

                        supportCard(tint: .blue) {
                            Text("Public Support Link")
                                .font(.subheadline.weight(.semibold))

                            Text("Open the official support website used in App Store Connect, or email the support team directly.")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            if let websiteURL = viewModel.supportWebsiteURL {
                                Link(destination: websiteURL) {
                                    Label("Open Support Website", systemImage: "globe")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                            }

                            if let supportEmailURL = viewModel.supportEmailURL {
                                Link(destination: supportEmailURL) {
                                    Label("Email Support", systemImage: "envelope.fill")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.blue)
                            }

                            if let deleteAccountURL = viewModel.deleteAccountURL {
                                Link(destination: deleteAccountURL) {
                                    Label("Email Support For Account Deletion", systemImage: "trash.circle.fill")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                                .tint(.red)
                            }

                            Text(viewModel.supportWebsite)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)

                            Text(viewModel.supportEmail)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)

                            Text("Account deletion contact: \(viewModel.supportEmail)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(
            LinearGradient(
                colors: [
                    Color(.systemGroupedBackground),
                    Color(.secondarySystemGroupedBackground).opacity(0.38)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle("Support Center")
        .navigationBarTitleDisplayMode(.inline)
        .task { await viewModel.refresh() }
        .refreshable { await viewModel.refresh() }
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
    }

    @ViewBuilder
    private var heroCard: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.07, green: 0.19, blue: 0.33),
                            Color(red: 0.12, green: 0.37, blue: 0.51),
                            Color(red: 0.10, green: 0.49, blue: 0.67)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 12) {
                Text("Support Center")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Text("Need help?")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Text("Use phone, email, links, or live AI support to resolve account and app issues quickly.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))
            }
            .padding(18)

            Label("24/7", systemImage: "headphones")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .foregroundStyle(.white)
                .padding(12)
        }
        .shadow(color: Color.black.opacity(0.12), radius: 14, x: 0, y: 8)
    }

    @ViewBuilder
    private func supportItemCard(_ item: SupportItemRecord) -> some View {
        supportCard(tint: .blue) {
            Text(item.title ?? "Support")
                .font(.subheadline.weight(.semibold))

            if let value = item.value, !value.isEmpty {
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            actionView(for: item)
        }
    }

    @ViewBuilder
    private func actionView(for item: SupportItemRecord) -> some View {
        let normalizedType = normalizedSupportType(item)
        switch normalizedType {
        case "phone":
            Button {
                if let value = item.value, let url = telURL(from: value) {
                    openURL(url)
                }
            } label: {
                Label("Call Support", systemImage: "phone.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.blue)
        case "email":
            Button {
                if let value = item.value, let url = emailURL(from: value) {
                    openURL(url)
                }
            } label: {
                Label("Email Support", systemImage: "envelope.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.blue)
        case "url", "link":
            if let value = item.value, let url = safeExternalWebURL(from: value) {
                Link(destination: url) {
                    Label("Open Support Link", systemImage: "link")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            } else {
                Button {} label: {
                    Label("Open Support Link", systemImage: "link")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(true)
            }
        case "chat", "live_chat":
            NavigationLink {
                AIAssistantView(context: .supportCenter)
            } label: {
                Label("Open Live Chat", systemImage: "message.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.indigo)
        default:
            EmptyView()
        }
    }

    private func safeExternalWebURL(from raw: String) -> URL? {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        guard let url = URL(string: clean) else { return nil }
        let scheme = (url.scheme ?? "").lowercased()
        guard scheme == "https" || scheme == "http" else { return nil }
        return url
    }

    @ViewBuilder
    private func statusBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(.green)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.green.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.green.opacity(0.20), lineWidth: 1)
        )
    }

    private func normalizedSupportType(_ item: SupportItemRecord) -> String {
        let explicit = (item.type ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if !explicit.isEmpty { return explicit }

        let title = (item.title ?? "").lowercased()
        if title.contains("phone") { return "phone" }
        if title.contains("email") { return "email" }
        if title.contains("chat") { return "chat" }
        if title.contains("link") || title.contains("website") { return "url" }
        return ""
    }

    private func telURL(from raw: String) -> URL? {
        let digits = raw.filter { "0123456789+".contains($0) }
        guard !digits.isEmpty else { return nil }
        return URL(string: "tel://\(digits)")
    }

    private func emailURL(from raw: String) -> URL? {
        let email = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !email.isEmpty else { return nil }
        return URL(string: "mailto:\(email)")
    }

    @ViewBuilder
    private func supportCard<Content: View>(tint: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.systemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(tint.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.04), radius: 6, x: 0, y: 3)
    }
}

struct AmlCftQuestionnaireView: View {
    private let document = AmlCftQuestionnaireDocument.softSolutions

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard
                noticeCard
                snapshotCard

                ForEach(document.sections) { section in
                    sectionCard(section)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(
            LinearGradient(
                colors: [
                    Color(.systemGroupedBackground),
                    Color(.secondarySystemGroupedBackground).opacity(0.38)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle("AML/CFT")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var heroCard: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.07, green: 0.19, blue: 0.33),
                            Color(red: 0.12, green: 0.37, blue: 0.51),
                            Color(red: 0.10, green: 0.49, blue: 0.67)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 12) {
                Text("AML/CFT Questionnaire")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Text(document.title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Text(document.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))
            }
            .padding(18)

            Text("\(document.sections.count) Sections")
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .foregroundStyle(.white)
                .padding(12)
        }
        .shadow(color: Color.black.opacity(0.12), radius: 14, x: 0, y: 8)
    }

    @ViewBuilder
    private var noticeCard: some View {
        questionnaireCard(tint: .blue) {
            Label("User-facing compliance overview", systemImage: "shield.checkered")
                .font(.headline.weight(.semibold))
                .foregroundStyle(.blue)

            Text(document.notice)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private var snapshotCard: some View {
        questionnaireCard(tint: .indigo) {
            Label("Entity Snapshot", systemImage: "building.2.crop.circle")
                .font(.headline.weight(.semibold))
                .foregroundStyle(.indigo)

            ForEach(document.snapshotItems) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(item.value)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                }
                .padding(.vertical, 2)
            }
        }
    }

    @ViewBuilder
    private func sectionCard(_ section: AmlCftQuestionnaireSection) -> some View {
        questionnaireCard(tint: section.tint) {
            VStack(alignment: .leading, spacing: 12) {
                Label(section.title, systemImage: section.icon)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(section.tint)

                if let summary = section.summary {
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                ForEach(section.items.indices, id: \.self) { index in
                    let item = section.items[index]

                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.question)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)

                        Text(item.answer)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 2)

                    if index < section.items.count - 1 {
                        Divider()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func questionnaireCard<Content: View>(tint: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.systemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(tint.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.04), radius: 6, x: 0, y: 3)
    }
}

struct AmlCftQuestionnaireDocument {
    let title: String
    let subtitle: String
    let notice: String
    let snapshotItems: [AmlCftSnapshotItem]
    let sections: [AmlCftQuestionnaireSection]

    static let softSolutions = AmlCftQuestionnaireDocument(
        title: "SoftSolutions Technologies LLC",
        subtitle: "Structured AML/CFT, sanctions, KYC, and monitoring answers for users, partners, and reviewers who need a plain-language compliance overview.",
        notice: "SoftSolutions Technologies LLC is a software platform, not a licensed money services business. Regulated financial services, formal KYC, transaction reporting, and other licensed obligations are carried out by approved payment partners where required.",
        snapshotItems: [
            AmlCftSnapshotItem(label: "Full legal name", value: "SoftSolutions Technologies LLC"),
            AmlCftSnapshotItem(label: "Registered address", value: "2656 Natalia Drive, Columbus, Ohio, USA"),
            AmlCftSnapshotItem(label: "Primary business address", value: "Same as the registered address."),
            AmlCftSnapshotItem(label: "Date of incorporation", value: "March 28, 2025"),
            AmlCftSnapshotItem(label: "Ultimate beneficial owner", value: "Hamiduh Mulindwa (100% ownership, Managing Member)")
        ],
        sections: [
            AmlCftQuestionnaireSection(
                title: "Corporate Structure",
                icon: "building.columns.fill",
                tint: .indigo,
                summary: "Core entity and ownership answers from the questionnaire.",
                items: [
                    AmlCftQuestionnaireItem(
                        question: "Is the entity or a related entity duly licensed?",
                        answer: "No. SoftSolutions Technologies LLC is not a licensed money services business. It operates as a software platform and relies on licensed partners for regulated financial services."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "Can a license copy be provided?",
                        answer: "No license copy is provided because SoftSolutions Technologies LLC is not licensed as an MSB."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "What is the shareholding structure and ultimate beneficial ownership?",
                        answer: "SoftSolutions Technologies LLC is a single-member LLC. The ultimate beneficial owner is Hamiduh Mulindwa, who holds 100% ownership and serves as Managing Member."
                    )
                ]
            ),
            AmlCftQuestionnaireSection(
                title: "AML, CTF & Sanctions Programme",
                icon: "shield.lefthalf.filled",
                tint: .blue,
                summary: "How the platform handles screening, governance, and internal controls.",
                items: [
                    AmlCftQuestionnaireItem(
                        question: "Does the entity have an AML, CTF, and sanctions programme?",
                        answer: "Yes. SoftSolutions Technologies LLC maintains an internal AML/CFT and sanctions policy. Operational screening support is provided through ClearSanction Ltd."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "Is there an appointed MLRO or equivalent compliance lead?",
                        answer: "Compliance oversight is currently handled internally by senior management. A dedicated MLRO will be appointed as the company scales."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "Are adverse media, sanctions, and PEP screening performed?",
                        answer: "Yes. Screening is performed using ClearSanction datasets and tools for sanctions, politically exposed persons, and adverse media checks."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "How is beneficial ownership recorded?",
                        answer: "Beneficial ownership is documented internally. SoftSolutions Technologies LLC is a single-member LLC with Hamiduh Mulindwa as 100% owner."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "How are CDD, EDD, and transaction monitoring handled?",
                        answer: "SoftSolutions collects basic onboarding information and applies internal review logic. Formal regulated CDD, EDD, and transaction monitoring obligations are handled by licensed payment partners where required."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "Is there independent testing or periodic review?",
                        answer: "Internal reviews are performed periodically. External independent review will be expanded as the company grows."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "Is a risk assessment maintained?",
                        answer: "Yes. SoftSolutions maintains an internal risk assessment covering product, customer, behavioral, geographic, and operational risks."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "How are suspicious activity reporting and training handled?",
                        answer: "Potentially suspicious matters are reviewed internally and escalated to licensed partners when required. Internal staff receive training on data handling, security, and compliance responsibilities."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "Is the policy approved annually by management?",
                        answer: "Yes. SoftSolutions Technologies LLC reviews and approves its AML, CTF, and sanctions policy annually through senior management."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "Are third parties used for programme components?",
                        answer: "Yes. ClearSanction Ltd supports sanctions, PEP, and adverse media screening by aggregating global screening data and returning results through API and bulk screening tools. SoftSolutions remains responsible for interpreting those results and meeting its obligations."
                    )
                ]
            ),
            AmlCftQuestionnaireSection(
                title: "Policies & Procedures",
                icon: "doc.text.fill",
                tint: .teal,
                summary: "Documented controls that support prevention, detection, and escalation.",
                items: [
                    AmlCftQuestionnaireItem(
                        question: "Are documented policies and procedures in place to prevent money laundering, terrorist financing, and sanctions violations?",
                        answer: "Yes. SoftSolutions maintains internal AML/CFT and sanctions policies, with screening support from ClearSanction."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "How are anonymous or fictitious accounts prevented?",
                        answer: "SoftSolutions applies onboarding validation, restrictions on high-risk or disposable email domains, and monitoring for suspicious usage patterns. Screening support from ClearSanction helps reinforce these controls."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "Does the entity provide services to shell banks?",
                        answer: "No. SoftSolutions does not provide services to shell banks and does not knowingly establish relationships with such entities."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "How are PEPs, family members, and close associates addressed?",
                        answer: "SoftSolutions uses ClearSanction PEP datasets to identify and assess politically exposed persons, including family members and close associates. Final risk decisions remain with SoftSolutions."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "What is the screening process for sanctions, PEPs, and adverse media?",
                        answer: "Customer or entity details such as name, date of birth, nationality, and business information are screened against aggregated sanctions lists, PEP datasets, and adverse media sources. SoftSolutions reviews the results and determines the next action."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "Is there a defined risk tolerance statement or similar boundary document?",
                        answer: "Yes. Internal risk management policies cover data integrity, platform uptime, user behavior, security, and compliance-related boundaries."
                    )
                ]
            ),
            AmlCftQuestionnaireSection(
                title: "KYC, CDD & EDD",
                icon: "person.text.rectangle.fill",
                tint: .green,
                summary: "How onboarding data is collected and how regulated due diligence is split between the platform and partners.",
                items: [
                    AmlCftQuestionnaireItem(
                        question: "Does the entity verify customer identities?",
                        answer: "SoftSolutions collects basic customer information during onboarding. Formal identity verification is performed by licensed payment partners."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "What information is gathered and retained during due diligence?",
                        answer: "SoftSolutions collects customer identification details, expected activity, nature of business or employment, ownership structure, product usage, and the purpose and nature of the relationship."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "How are source of funds and source of wealth handled?",
                        answer: "Detailed source-of-funds and source-of-wealth verification is performed by licensed payment partners when required."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "Are ultimate beneficial owners and directors identified and verified?",
                        answer: "Yes. For SoftSolutions Technologies LLC, the ultimate beneficial owner is Hamiduh Mulindwa, and ownership has been verified internally through corporate formation documents."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "Do customers receive a risk classification?",
                        answer: "SoftSolutions applies an internal risk-based approach informed by sanctions, PEP, and adverse media screening results. Formal regulated risk classification is handled by licensed partners."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "Is there a risk-based approach to PEP screening and escalation?",
                        answer: "Yes. Potential matches identified through ClearSanction are reviewed internally and escalated when required to licensed payment partners."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "Are KYC reviews renewed on a defined periodic cycle?",
                        answer: "Formal KYC renewals and periodic review schedules are handled by licensed payment partners. SoftSolutions performs internal reviews based on platform activity and screening results."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "Which categories of customers or industries are restricted or subject to enhanced review?",
                        answer: "SoftSolutions applies internal restrictions to high-risk users, suspicious activity patterns, and sanctions or PEP-related matches, while regulated EDD requirements are enforced by licensed payment partners."
                    )
                ]
            ),
            AmlCftQuestionnaireSection(
                title: "Monitoring & Reporting",
                icon: "waveform.path.ecg.rectangle.fill",
                tint: .orange,
                summary: "How unusual behavior is detected, reviewed, and escalated.",
                items: [
                    AmlCftQuestionnaireItem(
                        question: "Does the entity maintain risk-based monitoring for suspicious activity?",
                        answer: "Yes. SoftSolutions maintains internal monitoring processes for unusual or suspicious platform activity."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "How are transactions or user activity monitored?",
                        answer: "Monitoring uses internal platform logic, automated alerts, and behavioral review. Regulated transaction monitoring is also performed by payment partners."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "What is reviewed manually?",
                        answer: "SoftSolutions manually reviews cases flagged through sanctions or PEP screening and unusual platform behavior patterns."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "Is the entity directly subject to suspicious transaction reporting obligations?",
                        answer: "No. SoftSolutions is not a regulated MSB, so regulated suspicious transaction reporting obligations are fulfilled by licensed payment partners. Relevant cases are escalated to those partners when needed."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "Are there procedures to review and escalate matters identified through monitoring?",
                        answer: "Yes. SoftSolutions maintains internal review and escalation processes for unusual activity and coordinates with licensed partners where regulated action is required."
                    )
                ]
            ),
            AmlCftQuestionnaireSection(
                title: "Sanctions Controls",
                icon: "globe.badge.chevron.backward",
                tint: .red,
                summary: "Management-approved sanctions controls and ongoing screening coverage.",
                items: [
                    AmlCftQuestionnaireItem(
                        question: "Is there a sanctions policy approved by management?",
                        answer: "Yes. SoftSolutions maintains sanctions screening controls and policies supported by ClearSanction data and reviewed by management."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "Are customers and beneficial owners screened during onboarding and regularly thereafter?",
                        answer: "Yes. Individuals and entities are screened during onboarding and periodically thereafter using ClearSanction's sanctions and PEP datasets."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "Which sanctions lists are used?",
                        answer: "SoftSolutions relies on ClearSanction's aggregated data, which includes UN, OFAC, OFSI, EU, other international watchlists, and PEP datasets."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "Does the entity have a physical presence in comprehensively sanctioned jurisdictions?",
                        answer: "No. SoftSolutions does not maintain branches, subsidiaries, or representative offices in comprehensively sanctioned jurisdictions."
                    )
                ]
            ),
            AmlCftQuestionnaireSection(
                title: "Training & Education",
                icon: "graduationcap.fill",
                tint: .purple,
                summary: "How staff and internal operators are prepared to handle compliance-related responsibilities.",
                items: [
                    AmlCftQuestionnaireItem(
                        question: "Is AML/CFT training provided?",
                        answer: "Yes. Relevant staff receive internal training on sanctions screening, data handling, security, and compliance responsibilities."
                    ),
                    AmlCftQuestionnaireItem(
                        question: "Who is covered by training?",
                        answer: "Internal personnel and other relevant workers are covered as appropriate for their responsibilities. Formal regulated AML/CFT training obligations are fulfilled by licensed partners where applicable."
                    )
                ]
            ),
            AmlCftQuestionnaireSection(
                title: "Audit & Review",
                icon: "checkmark.seal.fill",
                tint: .mint,
                summary: "Ongoing internal review and the role of licensed partners in regulated oversight.",
                items: [
                    AmlCftQuestionnaireItem(
                        question: "Is there an internal audit, testing function, or independent review process?",
                        answer: "SoftSolutions conducts internal reviews of compliance processes, platform activity, and screening workflows. Independent regulatory AML audits are not required for SoftSolutions because it is not a regulated MSB. Licensed payment partners conduct regulated audits and oversight where applicable."
                    )
                ]
            )
        ]
    )
}

struct AmlCftSnapshotItem: Identifiable {
    let label: String
    let value: String

    var id: String { label }
}

struct AmlCftQuestionnaireSection: Identifiable {
    let title: String
    let icon: String
    let tint: Color
    let summary: String?
    let items: [AmlCftQuestionnaireItem]

    var id: String { title }
}

struct AmlCftQuestionnaireItem: Identifiable {
    let question: String
    let answer: String

    var id: String { question }
}
