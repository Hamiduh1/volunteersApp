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
                AIAssistantView()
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
