import SwiftUI
import FirebaseCore

struct PrivacyPolicyView: View {
    @StateObject private var viewModel = PrivacyPolicyViewModel()

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard

                if viewModel.isLoading && viewModel.record == nil {
                    supportCard(tint: .orange) {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading privacy policy...")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    if let notice = viewModel.noticeMessage, !notice.isEmpty {
                        supportCard(tint: .orange) {
                            Text(notice)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }

                    supportCard(tint: .orange) {
                        Text(viewModel.record?.title ?? "Privacy Policy")
                            .font(.headline.weight(.semibold))

                        Text(viewModel.record?.content ?? "No privacy policy content found yet.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)

                        if let updatedAt = viewModel.record?.updatedAt?.dateValue() {
                            Text("Updated \(updatedAt.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    supportCard(tint: .orange) {
                        Text("Public Privacy Link")
                            .font(.headline.weight(.semibold))

                        Text("Open the hosted privacy policy page used for App Store submission and public reference.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if let publicURL = viewModel.publicPrivacyPolicyURL {
                            Link(destination: publicURL) {
                                Label("Open Web Privacy Policy", systemImage: "arrow.up.right.square")
                                    .font(.subheadline.weight(.semibold))
                            }

                            Text(viewModel.publicPrivacyPolicyURLString)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }

                        if let deleteAccountURL = viewModel.deleteAccountURL {
                            Link(destination: deleteAccountURL) {
                                Label("Email Support For Account Deletion", systemImage: "trash.circle.fill")
                                    .font(.subheadline.weight(.semibold))
                            }
                        }

                        Text("Support contact: \(viewModel.supportEmail)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)

                        Text("Account deletion contact: \(viewModel.deleteAccountContact)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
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
        .navigationTitle("Privacy Policy")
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
        supportCard(tint: .orange) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "hand.raised.fill")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.orange)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.orange.opacity(0.14)))

                VStack(alignment: .leading, spacing: 4) {
                    Text("Your Data & Privacy")
                        .font(.headline.weight(.semibold))
                    Text("Understand what data is used, why it is collected, and how we protect it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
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
    }
}
