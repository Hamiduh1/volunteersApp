import SwiftUI
import FirebaseCore

struct TermsAndConditionsView: View {
    @StateObject private var viewModel = TermsAndConditionsViewModel()

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard

                if viewModel.isLoading && viewModel.record == nil {
                    supportCard(tint: .purple) {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading terms...")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    if let notice = viewModel.noticeMessage, !notice.isEmpty {
                        supportCard(tint: .purple) {
                            Text(notice)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }

                    supportCard(tint: .purple) {
                        Text(viewModel.record?.title ?? "Terms and Conditions")
                            .font(.headline.weight(.semibold))

                        Text(viewModel.record?.content ?? "No terms content found yet.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)

                        if let updatedAt = viewModel.record?.updatedAt?.dateValue() {
                            Text("Updated \(updatedAt.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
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
        .navigationTitle("Terms & Conditions")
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
        supportCard(tint: .purple) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "doc.text.fill")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.purple)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.purple.opacity(0.14)))

                VStack(alignment: .leading, spacing: 4) {
                    Text("Platform Terms")
                        .font(.headline.weight(.semibold))
                    Text("Review your rights and responsibilities when using community, wallet, and messaging features.")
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
