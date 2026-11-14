import SwiftUI

struct AIAssistantView: View {
    @StateObject private var viewModel: AIAssistantViewModel
    @FocusState private var queryFocused: Bool
    @Environment(\.openURL) private var openURL

    private let typingIndicatorID = "assistant-typing"

    init(context: AIAssistantContext = .general) {
        _viewModel = StateObject(wrappedValue: AIAssistantViewModel(context: context))
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    header
                        .padding(.bottom, 4)

                    ForEach(viewModel.messages) { message in
                        messageRow(message)
                            .id(message.id)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                    if viewModel.isThinking {
                        TypingIndicatorRow()
                            .id(typingIndicatorID)
                            .transition(.opacity)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .animation(.snappy, value: viewModel.messages)
                .animation(.snappy, value: viewModel.isThinking)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                composer
            }
            .onChange(of: viewModel.messages.count) { _, _ in
                scrollToBottom(proxy)
            }
            .onChange(of: viewModel.isThinking) { _, _ in
                scrollToBottom(proxy)
            }
        }
        .navigationTitle("AI Assistant")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        viewModel.clearConversation()
                    } label: {
                        Label("New conversation", systemImage: "square.and.pencil")
                    }
                    .disabled(!viewModel.hasConversation || viewModel.isThinking)

                    Button {
                        if let url = viewModel.generalSupportDraft.mailtoURL {
                            openURL(url)
                        }
                    } label: {
                        Label("Email support", systemImage: "envelope")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Assistant options")
            }
        }
        .task {
            await viewModel.loadFaq()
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

    private var header: some View {
        HStack(spacing: 12) {
            AssistantAvatar(size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text("Volunteers Assistant")
                    .font(.headline)
                Text("Helping with \(viewModel.contextTitle) · Replies in seconds")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private func messageRow(_ message: AIAssistantMessage) -> some View {
        if message.isUser {
            HStack {
                Spacer(minLength: 48)
                Text(message.text)
                    .font(.body)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        UnevenRoundedRectangle(
                            topLeadingRadius: 20,
                            bottomLeadingRadius: 20,
                            bottomTrailingRadius: 6,
                            topTrailingRadius: 20,
                            style: .continuous
                        )
                        .fill(Color.accentColor.gradient)
                    )
                    .textSelection(.enabled)
            }
        } else {
            HStack(alignment: .top, spacing: 10) {
                AssistantAvatar(size: 28)
                VStack(alignment: .leading, spacing: 8) {
                    Text(Self.markdown(message.text))
                        .font(.body)
                        .foregroundStyle(.primary)
                        .tint(.accentColor)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(
                            UnevenRoundedRectangle(
                                topLeadingRadius: 6,
                                bottomLeadingRadius: 20,
                                bottomTrailingRadius: 20,
                                topTrailingRadius: 20,
                                style: .continuous
                            )
                            .fill(Color(.secondarySystemGroupedBackground))
                        )
                        .textSelection(.enabled)

                    if let state = message.supportState {
                        supportFooter(for: message, state: state)
                    }
                }
                Spacer(minLength: 24)
            }
        }
    }

    @ViewBuilder
    private func supportFooter(for message: AIAssistantMessage, state: AIAssistantSupportState) -> some View {
        switch state {
        case .offered:
            if message.id == viewModel.messages.last?.id {
                Button {
                    viewModel.requestSupport(for: message.id)
                } label: {
                    Label("Didn’t help? Send to support", systemImage: "envelope")
                        .font(.footnote.weight(.medium))
                }
                .buttonStyle(.borderless)
                .padding(.leading, 4)
            }
        case .sending:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                Text("Sending to support…")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
        case .sent(let emailSent):
            Label(
                emailSent ? "Sent to support. They’ll reply by email." : "Saved for the support team. They’ll follow up.",
                systemImage: "checkmark.circle.fill"
            )
            .font(.footnote.weight(.medium))
            .foregroundStyle(.green)
            .padding(.leading, 4)
        case .failed:
            VStack(alignment: .leading, spacing: 6) {
                Label("Couldn’t reach support from the app.", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.orange)
                Button {
                    if let url = viewModel.supportDraft(for: message).mailtoURL {
                        openURL(url)
                    }
                } label: {
                    Label("Email support instead", systemImage: "envelope.fill")
                        .font(.footnote.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .tint(.orange)
            }
            .padding(.leading, 4)
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            suggestionsMenu

            TextField("Ask anything about the app", text: $viewModel.query, axis: .vertical)
                .lineLimit(1...5)
                .submitLabel(.send)
                .focused($queryFocused)
                .onSubmit { sendQuery() }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .glassEffect(.regular, in: .rect(cornerRadius: 22))

            Button {
                sendQuery()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.body.weight(.bold))
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.circle)
            .disabled(!viewModel.canSend)
            .accessibilityLabel("Send")
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    private var suggestionsMenu: some View {
        Menu {
            Section("Suggested for \(viewModel.contextTitle)") {
                ForEach(viewModel.quickPrompts, id: \.self) { prompt in
                    Button(prompt) { viewModel.send(prompt) }
                }
            }
            if !viewModel.faqQuestions.isEmpty {
                Section("Common questions") {
                    ForEach(viewModel.faqQuestions.prefix(12), id: \.self) { question in
                        Button(question) { viewModel.send(question) }
                    }
                }
            }
        } label: {
            Image(systemName: "text.bubble")
                .font(.body.weight(.semibold))
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .disabled(viewModel.isThinking)
        .accessibilityLabel("Common questions")
    }

    private func sendQuery() {
        guard viewModel.canSend else { return }
        viewModel.send()
        queryFocused = true
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.snappy) {
            if viewModel.isThinking {
                proxy.scrollTo(typingIndicatorID, anchor: .bottom)
            } else if let lastID = viewModel.messages.last?.id {
                proxy.scrollTo(lastID, anchor: .bottom)
            }
        }
    }

    private static func markdown(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

private struct AssistantAvatar: View {
    let size: CGFloat

    var body: some View {
        Image(systemName: "sparkles")
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                Circle().fill(
                    LinearGradient(
                        colors: [Color.indigo, Color.blue, Color.cyan],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            )
            .accessibilityHidden(true)
    }
}

private struct TypingIndicatorRow: View {
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            AssistantAvatar(size: 28)
            TimelineView(.animation(minimumInterval: 0.3)) { timeline in
                let step = Int(timeline.date.timeIntervalSinceReferenceDate / 0.3) % 3
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { index in
                        Circle()
                            .fill(Color.secondary)
                            .frame(width: 7, height: 7)
                            .opacity(index == step ? 1 : 0.35)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(
                    Capsule().fill(Color(.secondarySystemGroupedBackground))
                )
            }
            .accessibilityLabel("Assistant is typing")
            Spacer()
        }
    }
}
