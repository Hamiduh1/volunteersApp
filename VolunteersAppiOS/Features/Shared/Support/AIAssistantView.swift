import SwiftUI

struct AIAssistantView: View {
    @StateObject private var viewModel: AIAssistantViewModel
    @FocusState private var queryFocused: Bool
    @Environment(\.openURL) private var openURL

    init(context: AIAssistantContext = .general) {
        _viewModel = StateObject(wrappedValue: AIAssistantViewModel(context: context))
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    heroCard
                    composerCard
                    conversationCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .onChange(of: viewModel.messages.count) { _, _ in
                if let lastId = viewModel.messages.last?.id {
                    withAnimation {
                        proxy.scrollTo(lastId, anchor: .bottom)
                    }
                }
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
        }
        .navigationTitle("AI Assistant")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await viewModel.loadFaq()
            queryFocused = true
        }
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
                Text("AI Support Desk")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Text(viewModel.contextTitle)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Text(viewModel.contextSummary)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))

                HStack(spacing: 8) {
                    heroMetricPill("FAQs", value: "\(viewModel.faqItems.count)", icon: "questionmark.circle")
                    heroMetricPill("Messages", value: "\(viewModel.messages.count)", icon: "bubble.left.and.bubble.right")
                }
            }
            .padding(18)

            Label("Live", systemImage: "sparkles")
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
    private var composerCard: some View {
        assistantCard(tint: .blue) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.blue)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.blue.opacity(0.14)))

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Ask Anything")
                            .font(.headline.weight(.semibold))
                        Text("Type your question or use a context prompt for this screen.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if !viewModel.quickPrompts.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(viewModel.quickPrompts, id: \.self) { prompt in
                                Button(prompt) {
                                    viewModel.query = prompt
                                    queryFocused = true
                                }
                                .buttonStyle(.bordered)
                                .font(.caption)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                HStack(spacing: 8) {
                    Menu {
                        if viewModel.faqItems.isEmpty {
                            Text("No FAQs yet")
                        } else {
                            ForEach(viewModel.faqItems.prefix(10)) { item in
                                Button(item.question ?? "FAQ") {
                                    viewModel.useSuggestion(item)
                                    queryFocused = true
                                }
                            }
                        }
                    } label: {
                        Label("FAQ", systemImage: "chevron.down.circle.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)

                    TextField("Ask AI about the app...", text: $viewModel.query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(Color(.tertiarySystemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .focused($queryFocused)

                    Button("Send") {
                        viewModel.send()
                        queryFocused = true
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if !viewModel.faqItems.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(viewModel.faqItems.prefix(6)) { item in
                                Button(item.question ?? "FAQ") {
                                    viewModel.useSuggestion(item)
                                    queryFocused = true
                                }
                                .buttonStyle(.bordered)
                                .font(.caption)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                if let notice = viewModel.noticeMessage, !notice.isEmpty {
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var conversationCard: some View {
        assistantCard(tint: .indigo) {
            VStack(alignment: .leading, spacing: 10) {
                Label("Conversation", systemImage: "bubble.left.and.bubble.right.fill")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.indigo)

                if viewModel.isLoading && viewModel.messages.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading AI support...")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                } else if viewModel.messages.isEmpty {
                    Text("No messages yet. Start with a question above.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(viewModel.messages) { message in
                            HStack(alignment: .bottom, spacing: 8) {
                                if message.role == "user" {
                                    Spacer(minLength: 28)
                                }

                                VStack(alignment: message.role == "user" ? .trailing : .leading, spacing: 4) {
                                    Text(message.text)
                                        .font(.subheadline)
                                        .padding(11)
                                        .foregroundStyle(message.role == "user" ? .white : .primary)
                                        .background(
                                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                                .fill(
                                                    message.role == "user"
                                                    ? LinearGradient(
                                                        colors: [Color.blue, Color.cyan],
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    )
                                                    : LinearGradient(
                                                        colors: [
                                                            Color(.secondarySystemGroupedBackground),
                                                            Color(.tertiarySystemGroupedBackground)
                                                        ],
                                                        startPoint: .top,
                                                        endPoint: .bottom
                                                    )
                                                )
                                        )

                                    Text(message.createdAt.formatted(date: .omitted, time: .shortened))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)

                                    if message.role != "user", let draft = message.supportDraft {
                                        Button {
                                            Task {
                                                if let url = await viewModel.escalateToSupport(using: draft) {
                                                    await MainActor.run {
                                                        openURL(url)
                                                    }
                                                }
                                            }
                                        } label: {
                                            Label("Open Email Copy With My Details", systemImage: "envelope.badge.fill")
                                                .font(.caption.weight(.semibold))
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .tint(.orange)

                                        Text("Use this if you also want a personal email copy. The app already forwards the same escalation details when AI is unsure.")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .id(message.id)

                                if message.role != "user" {
                                    Spacer(minLength: 28)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func heroMetricPill(_ title: String, value: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption2.weight(.bold))
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.caption.weight(.bold))
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.86))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .foregroundStyle(.white)
    }

    @ViewBuilder
    private func assistantCard<Content: View>(tint: Color, @ViewBuilder content: () -> Content) -> some View {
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
