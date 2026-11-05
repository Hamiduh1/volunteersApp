import SwiftUI
import FirebaseCore

struct MyBulletinAdsView: View {
    let user: AppSessionUser
    @ObservedObject var viewModel: SponsoredContentViewModel

    @State private var selected: AdvertisementRecord?
    @State private var editing: AdvertisementRecord?
    @State private var pendingDelete: AdvertisementRecord?

    private var mine: [AdvertisementRecord] {
        viewModel.visibleAdvertisements(for: user.uid)
            .filter { ($0.ownerId ?? "") == user.uid }
            .sorted {
                if $0.isResolved != $1.isResolved { return !$0.isResolved }
                return ($0.timestamp?.dateValue() ?? .distantPast) > ($1.timestamp?.dateValue() ?? .distantPast)
            }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if mine.isEmpty {
                    ContentUnavailableView(
                        "No ads up",
                        systemImage: "pin",
                        description: Text("Ads you post show up here until they're resolved or their time runs out.")
                    )
                    .padding(.top, 40)
                } else {
                    Text("Ads come down automatically when their 7 or 30 days run out, or 24 hours after you mark them resolved.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    ForEach(Array(mine.enumerated()), id: \.element.sponsoredStableRowId) { index, ad in
                        BulletinAdCard(ad: ad, isOwner: true, tone: .forPosition(index)) { selected = ad }
                    }
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("My ads")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $selected) { ad in
            NavigationStack {
                BulletinAdDetailView(
                    user: user,
                    viewModel: viewModel,
                    listing: ad,
                    onEdit: { current in
                        selected = nil
                        editing = current
                    },
                    onDelete: { current in
                        selected = nil
                        pendingDelete = current
                    }
                )
            }
        }
        .sheet(item: $editing) { ad in
            NavigationStack {
                if ad.isBulletinAd {
                    PostBulletinAdView(user: user, viewModel: viewModel, editing: ad) { editing = nil }
                } else {
                    CreateAdvertisementView(user: user, viewModel: viewModel, existingAd: ad) { editing = nil }
                }
            }
        }
        .confirmationDialog(
            "Delete this ad?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                guard let id = pendingDelete?.id, !id.isEmpty else { return }
                Task { await viewModel.deleteAdvertisement(adId: id, user: user) }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("People won't see it anymore. This can't be undone.")
        }
    }
}
