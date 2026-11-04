import SwiftUI
import FirebaseCore

struct BulletinAdDetailView: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: SponsoredContentViewModel
    let listing: AdvertisementRecord
    let onEdit: (AdvertisementRecord) -> Void
    let onDelete: (AdvertisementRecord) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var confirmResolve = false
    @State private var reportTarget: ContentReportTarget?
    @State private var gallery: SponsoredFeedMediaViewerContext?

    /// Prefer the live copy so edits and "resolved" show up while the page is open.
    private var ad: AdvertisementRecord {
        guard let id = listing.id, !id.isEmpty else { return listing }
        return viewModel.advertisements.first { $0.id == id } ?? listing
    }

    private var ownerId: String { (ad.ownerId ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isOwner: Bool { !ownerId.isEmpty && ownerId == user.uid }
    private var invitationSent: Bool { viewModel.isInvitationSent(to: ownerId) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                factsCard
                if let text = ad.description?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                    Text(text)
                        .font(.body)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                photos
                websiteRow
                safetyNote
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(ad.bulletinType.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Done") { dismiss() }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: ad.bulletinShareText) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Share")
                if !isOwner, !ownerId.isEmpty {
                    Menu {
                        Button(role: .destructive) {
                            reportTarget = ContentReportTarget(
                                kind: .bulletinAd,
                                reportedUid: ownerId,
                                reportedName: ad.sponsoredAdvertiserDisplayName,
                                contextLabel: "Ad: \(ContentReportTarget.preview(ad.title))",
                                contentPath: ad.id.map { "advertisements/\($0)" }
                            )
                        } label: {
                            Label("Report ad", systemImage: "flag")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("More")
                }
            }
        }
        .safeAreaInset(edge: .bottom) { bottomBar }
        .confirmationDialog(
            ad.isLostUrgent ? "Mark as found?" : "Mark as resolved?",
            isPresented: $confirmResolve,
            titleVisibility: .visible
        ) {
            Button(ad.isLostUrgent ? "Mark as found" : "Mark as resolved") {
                Task { await viewModel.resolveBulletinAd(ad) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Everyone will see it's resolved, and the ad comes down in 24 hours.")
        }
        .fullScreenCover(item: $gallery) { ctx in
            SponsoredFeedMediaGalleryView(
                items: ctx.items,
                startIndex: ctx.startIndex,
                backTitle: ctx.backTitle,
                onClose: { gallery = nil }
            )
        }
        .sheet(item: $reportTarget) { target in
            ContentReportSheet(target: target, isAlreadyBlocked: false) { reason, details, alsoBlock in
                do {
                    try await ContentSafetyActions.submitReport(target: target, reporter: user, reason: reason, details: details)
                    if alsoBlock {
                        try await ContentSafetyActions.block(
                            blocker: user,
                            blockedUid: target.reportedUid,
                            blockedName: target.reportedName,
                            profileImageUrl: nil
                        )
                    }
                    viewModel.statusMessage = "Thanks. Our team will review this ad."
                    return true
                } catch {
                    viewModel.errorMessage = AppErrorMapper.message(from: error)
                    return false
                }
            }
        }
    }

    // MARK: - Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: ad.bulletinType.iconName)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(ad.bulletinTint)
                BulletinBadge(ad: ad)
                Spacer(minLength: 0)
                if let label = ad.bulletinExpiryLabel {
                    Label(label, systemImage: "hourglass")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle((ad.bulletinDaysLeft ?? 99) <= 2 ? Color.orange : Color.secondary)
                }
            }
            Text(ad.title ?? "Untitled")
                .font(.title2.weight(.bold))
                .strikethrough(ad.isResolved)
                .fixedSize(horizontal: false, vertical: true)
            Text(postedLine)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if ad.isResolved {
                Label(
                    ad.isLostUrgent || ad.bulletinDocumentState == .lost || ad.bulletinType == .lost
                        ? "The owner has it back. Thanks for looking out."
                        : "The poster marked this as resolved.",
                    systemImage: "checkmark.seal.fill"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.green)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(ad.bulletinTint.opacity(0.10), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var postedLine: String {
        var parts: [String] = []
        if let posted = ad.sponsoredRelativePostedLabel { parts.append("Posted \(posted)") }
        parts.append(isOwner ? "by you" : "by \(ad.sponsoredAdvertiserDisplayName)")
        return parts.joined(separator: " ")
    }

    @ViewBuilder
    private var factsCard: some View {
        let place = ad.bulletinLocation
        let when = ad.bulletinWhenText
        if place != nil || when != nil {
            VStack(spacing: 0) {
                if let place {
                    factRow(
                        label: ad.bulletinType.whereLabel(documentState: ad.bulletinDocumentState),
                        value: place,
                        icon: "mappin.and.ellipse"
                    ) {
                        if let url = ad.bulletinMapURL {
                            Button("Open in Maps") { openURL(url) }
                                .font(.footnote.weight(.semibold))
                        }
                    }
                }
                if place != nil, when != nil { Divider().padding(.leading, 48) }
                if let when {
                    factRow(
                        label: ad.bulletinType.whenLabel,
                        value: when,
                        icon: ad.bulletinType == .ad ? "clock" : "calendar"
                    ) { EmptyView() }
                }
            }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func factRow<Trailing: View>(
        label: String,
        value: String,
        icon: String,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(ad.bulletinTint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.body)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(14)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var photos: some View {
        let media = ad.bulletinPhotos
        if !media.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(media.enumerated()), id: \.offset) { index, record in
                        Button {
                            gallery = SponsoredFeedMediaViewerContext(
                                items: media,
                                startIndex: index,
                                backTitle: ad.title ?? "Ad"
                            )
                        } label: {
                            MarketplaceCoverImage(media: record)
                                .frame(width: 110, height: 110)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Photo \(index + 1) of \(media.count)")
                    }
                }
            }
        } else if ad.isFoundDocument {
            Label("Photos are hidden on found documents to protect the owner's identity.", systemImage: "eye.slash")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var websiteRow: some View {
        if let raw = ad.targetUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty,
           let url = URL(string: raw),
           url.scheme?.lowercased() == "https" {
            Button {
                openURL(url)
            } label: {
                HStack {
                    Label(url.host ?? raw, systemImage: "safari")
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.caption.weight(.bold))
                }
                .padding(14)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var safetyNote: some View {
        let text: String? = {
            switch ad.bulletinType {
            case .lost, .found:
                return "Never pay to get an item back. Ask the owner to describe it before handing it over, and meet somewhere public."
            case .document:
                return "Hand documents over at a police station or another public place. Ask the owner to describe the document first."
            case .ad:
                return "Don't pay in advance to people you haven't met."
            case .notice:
                return nil
            }
        }()
        if let text {
            Label(text, systemImage: "shield.lefthalf.filled")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 2)
        }
    }

    // MARK: - Actions

    @ViewBuilder
    private var bottomBar: some View {
        if isOwner {
            HStack(spacing: 10) {
                if ad.isBulletinAd, !ad.isResolved {
                    Button {
                        confirmResolve = true
                    } label: {
                        Label(ad.isLostUrgent ? "Mark as found" : "Mark as resolved", systemImage: "checkmark.circle.fill")
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                }
                Menu {
                    if !ad.isResolved {
                        Button { onEdit(ad) } label: { Label("Edit", systemImage: "pencil") }
                    }
                    Button(role: .destructive) { onDelete(ad) } label: { Label("Delete", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("More actions")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
        } else if !ad.isResolved {
            HStack(spacing: 10) {
                ForEach(ad.bulletinContactMethods) { method in
                    contactButton(method)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
        }
    }

    @ViewBuilder
    private func contactButton(_ method: BulletinContactMethod) -> some View {
        let isPrimary = method == ad.bulletinContactMethods.first
        let button = Button {
            switch method {
            case .chat:
                Task { await viewModel.sendAdChatInvitation(user: user, ad: ad) }
            case .call:
                if let url = ad.bulletinCallURL { openURL(url) }
            case .whatsapp:
                if let url = ad.bulletinWhatsAppURL { openURL(url) }
            }
        } label: {
            Label(
                method == .chat && invitationSent ? "Requested" : method.title,
                systemImage: method == .chat && invitationSent ? "checkmark" : method.iconName
            )
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 34)
        }
        .disabled(method == .chat && invitationSent)

        if isPrimary {
            button.buttonStyle(.borderedProminent).tint(ad.bulletinTint)
        } else {
            button.buttonStyle(.bordered)
        }
    }
}
