import SwiftUI

/// Private note on a profile. Only the profile owner sees it; replies happen on Blind Date.
struct DatingCommentComposerSheet: View {
    let profile: DatingProfileRecord
    let onSend: (String) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var isSending = false
    @FocusState private var isFocused: Bool

    private let suggestions = [
        "Love your photos",
        "Your bio made me smile",
        "We have a lot in common",
        "What's your idea of a perfect date?"
    ]

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 12) {
                        avatar
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Comment on \(profile.displayName)'s profile")
                                .font(.headline)
                            Text("Only \(profile.displayName) sees this. You can update it once a day.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    ZStack(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("Say something that stands out…")
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 8)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $text)
                            .focused($isFocused)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 120)
                            .onChange(of: text) { _, newValue in
                                if newValue.count > DatingProfileCatalog.maxCommentLength {
                                    text = String(newValue.prefix(DatingProfileCatalog.maxCommentLength))
                                }
                            }
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )
                    .overlay(alignment: .bottomTrailing) {
                        Text("\(text.count)/\(DatingProfileCatalog.maxCommentLength)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(10)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(suggestions, id: \.self) { suggestion in
                                Button(suggestion) { text = suggestion }
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(Capsule().fill(Color.pink.opacity(0.12)))
                                    .foregroundStyle(.pink)
                                    .buttonStyle(.plain)
                            }
                        }
                    }

                    Label(
                        "Only \(profile.displayName) sees this. If they like you back, you can chat on Blind Date.",
                        systemImage: "lock.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .navigationTitle("Comment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSending {
                        ProgressView()
                    } else {
                        Button("Send") {
                            Task {
                                isSending = true
                                let sent = await onSend(trimmed)
                                isSending = false
                                if sent { dismiss() }
                            }
                        }
                        .fontWeight(.bold)
                        .disabled(trimmed.isEmpty)
                    }
                }
            }
            .onAppear { isFocused = true }
        }
        .presentationDetents([.medium, .large])
    }

    private var avatar: some View {
        Group {
            if let url = profile.normalizedImageURLs.first {
                DateHubCachedRemoteImage(urlString: url, contentMode: .fill, accessibilityLabel: profile.displayName)
            } else {
                ZStack {
                    LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Text(profile.profileInitials)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(Circle())
    }
}

/// A comment someone left on my profile, shown on their profile and in Likes You.
struct DatingReceivedCommentCard: View {
    let comment: DatingCommentRecord
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(compact ? "Comment" : "Their comment to you", systemImage: "text.bubble.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(.pink)
            Text("“\(comment.text)”")
                .font(compact ? .caption : .subheadline)
                .foregroundStyle(.primary)
                .lineLimit(compact ? 3 : nil)
                .fixedSize(horizontal: false, vertical: !compact)
            if !compact {
                Text("Like them back, then reply on Blind Date.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(compact ? 10 : 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.pink.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.pink.opacity(0.2), lineWidth: 1)
        )
    }
}
