import SwiftUI
import UIKit

enum DatingLoopMode: String, CaseIterable, Identifiable {
    case swipe
    case people
    case photos

    var id: String { rawValue }

    var title: String {
        switch self {
        case .swipe: return "Swipe"
        case .people: return "People"
        case .photos: return "Photos"
        }
    }
}

/// Full-bleed photo viewer: tap the right half for the next photo, the left half for the previous one.
struct DatingPhotoCarousel: View {
    let urls: [String]
    let initials: String
    let name: String
    @Binding var index: Int

    private var safeIndex: Int {
        guard !urls.isEmpty else { return 0 }
        return min(max(index, 0), urls.count - 1)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                if urls.isEmpty {
                    placeholder
                } else {
                    DateHubCachedRemoteImage(
                        urlString: urls[safeIndex],
                        contentMode: .fill,
                        accessibilityLabel: "\(name) photo \(safeIndex + 1) of \(urls.count)"
                    )
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .id(urls[safeIndex])
                }

                if urls.count > 1 {
                    progressBars
                        .padding(.horizontal, 10)
                        .padding(.top, 8)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { location in
                step(forward: location.x >= geo.size.width / 2)
            }
        }
        .task(id: urls) {
            for url in urls.prefix(4) {
                _ = await DateHubImageLoader.shared.loadImage(from: url)
            }
        }
    }

    private func step(forward: Bool) {
        guard urls.count > 1 else { return }
        let next = safeIndex + (forward ? 1 : -1)
        guard urls.indices.contains(next) else {
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.6)
            return
        }
        index = next
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private var progressBars: some View {
        HStack(spacing: 4) {
            ForEach(0..<urls.count, id: \.self) { barIndex in
                Capsule()
                    .fill(barIndex == safeIndex ? Color.white : Color.white.opacity(0.38))
                    .frame(height: 4)
            }
        }
        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
        .accessibilityHidden(true)
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [Color.pink.opacity(0.9), Color.purple.opacity(0.8)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Text(initials)
                .font(.system(size: 72, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.92))
        }
    }
}

struct DatingSwipeCard: View {
    let profile: DatingProfileRecord
    @Binding var photoIndex: Int
    /// -1 (fully passed) ... 1 (fully liked); drives the LIKE / NOPE stamps.
    var decisionProgress: CGFloat = 0
    /// 0 ... 1 while dragging upward; drives the SUPER LIKE stamp.
    var superLikeProgress: CGFloat = 0
    var sharedInterests: Set<String> = []
    var superLikedYou = false
    let onOpenProfile: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            DatingPhotoCarousel(
                urls: profile.normalizedImageURLs,
                initials: profile.profileInitials,
                name: profile.displayName,
                index: $photoIndex
            )

            LinearGradient(
                colors: [.clear, .black.opacity(0.35), .black.opacity(0.85)],
                startPoint: .init(x: 0.5, y: 0.45),
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            infoPanel
        }
        .overlay(alignment: .topLeading) {
            stamp("LIKE", color: .green, angle: -14)
                .opacity(Double(max(0, min(1, decisionProgress))))
                .padding(.top, 36)
                .padding(.leading, 22)
        }
        .overlay(alignment: .topTrailing) {
            stamp("NOPE", color: .red, angle: 14)
                .opacity(Double(max(0, min(1, -decisionProgress))))
                .padding(.top, 36)
                .padding(.trailing, 22)
        }
        .overlay(alignment: .center) {
            stamp("SUPER LIKE", color: .blue, angle: -8)
                .opacity(Double(max(0, min(1, superLikeProgress))))
                .offset(y: 40)
        }
        .overlay(alignment: .top) {
            if superLikedYou {
                Label("Super Liked you", systemImage: "star.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.blue))
                    .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
                    .padding(.top, 22)
                    .allowsHitTesting(false)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 14, x: 0, y: 8)
    }

    private var infoPanel: some View {
        Button(action: onOpenProfile) {
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(profile.nameWithAge)
                        .font(.system(.title, design: .rounded, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)

                    if !profile.country.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Label(profile.country, systemImage: "mappin.and.ellipse")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.92))
                    }

                    if let goal = profile.goal {
                        Text("\(goal.emoji) \(goal.title)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.ultraThinMaterial, in: Capsule())
                    } else if let lookingFor = profile.lookingForSummary {
                        Label(lookingFor, systemImage: "heart.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.ultraThinMaterial, in: Capsule())
                    }

                    if !profile.interests.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(cardInterests, id: \.self) { interest in
                                let shared = sharedInterests.contains(interest)
                                Text(interest)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(
                                        Capsule().fill(shared ? Color.pink.opacity(0.85) : Color.white.opacity(0.18))
                                    )
                            }
                        }
                    }

                    let bio = profile.bio.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !bio.isEmpty {
                        Text(bio)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .white.opacity(0.28))
                    .accessibilityLabel("Open full profile")
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Shared interests first, at most three so the row fits on one line.
    private var cardInterests: [String] {
        let shared = profile.interests.filter { sharedInterests.contains($0) }
        let others = profile.interests.filter { !sharedInterests.contains($0) }
        return Array((shared + others).prefix(3))
    }

    private func stamp(_ text: String, color: Color, angle: Double) -> some View {
        Text(text)
            .font(.system(size: 38, weight: .heavy, design: .rounded))
            .tracking(2)
            .foregroundStyle(color)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(color, lineWidth: 4)
            )
            .rotationEffect(.degrees(angle))
            .accessibilityHidden(true)
    }
}

struct DatingSwipeDeckView: View {
    @Bindable var viewModel: DateHubViewModel
    let onOpenProfile: (DatingProfileRecord) -> Void
    let onOpenProfileEditor: () -> Void
    let onOpenFilters: () -> Void
    let onShowList: () -> Void

    private enum Decision {
        case like
        case superLike
        case pass
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragOffset: CGSize = .zero
    @State private var leavingIds: Set<String> = []
    @State private var decisionInFlightIds: Set<String> = []
    @State private var photoIndexByProfile: [String: Int] = [:]
    @State private var pastThreshold = false
    @State private var showProfileRequired = false
    @State private var showSuperLikeLimit = false
    @State private var commentTarget: DatingProfileRecord?

    private let swipeThreshold: CGFloat = 110
    private let flyOutDistance: CGFloat = 640

    private var deck: [DatingProfileRecord] {
        viewModel.datingDeckProfiles.filter { !leavingIds.contains($0.uid) }
    }

    private var dragProgress: CGFloat {
        max(-1, min(1, dragOffset.width / swipeThreshold))
    }

    private var superLikeProgress: CGFloat {
        guard abs(dragOffset.width) < swipeThreshold else { return 0 }
        return max(0, min(1, -dragOffset.height / (swipeThreshold * 1.2)))
    }

    private var mySharedInterests: Set<String> {
        Set(viewModel.myDatingProfile?.interests ?? viewModel.profileInterests)
    }

    var body: some View {
        VStack(spacing: 16) {
            if viewModel.isLoading && viewModel.datingProfiles.isEmpty {
                loadingCard
            } else if let top = deck.first {
                GeometryReader { geo in
                    ZStack {
                        ForEach(Array(deck.prefix(3).enumerated().reversed()), id: \.element.uid) { depth, profile in
                            card(for: profile, depth: depth, size: geo.size)
                        }
                    }
                }
                actionBar(for: top)
            } else {
                emptyState
            }
        }
        .onChange(of: viewModel.datingDeckProfiles.count) {
            viewModel.loadMoreDatingProfilesIfNeeded()
        }
        .alert("Create your profile first", isPresented: $showProfileRequired) {
            Button("Create profile", action: onOpenProfileEditor)
            Button("Not now", role: .cancel) {}
        } message: {
            Text("A like shares your dating profile. Add photos and a short bio so they can see who you are.")
        }
        .alert("No Super Likes left today", isPresented: $showSuperLikeLimit) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("You get ^[\(DatingProfileCatalog.superLikesPerDay) free Super Like](inflect: true) every day. Come back tomorrow, or send a regular like now.")
        }
        .sheet(item: $commentTarget) { profile in
            DatingCommentComposerSheet(profile: profile) { text in
                await viewModel.sendDatingComment(to: profile.uid, text: text)
            }
        }
    }

    @ViewBuilder
    private func card(for profile: DatingProfileRecord, depth: Int, size: CGSize) -> some View {
        let isTop = depth == 0
        let lift = min(1, max(abs(dragProgress), superLikeProgress))
        let restingScale = 1 - CGFloat(depth) * 0.05
        let scale = isTop ? 1 : restingScale + (depth == 1 ? 0.05 * lift : 0)
        let yOffset = isTop ? 0 : CGFloat(depth) * 14 - (depth == 1 ? 14 * lift : 0)

        DatingSwipeCard(
            profile: profile,
            photoIndex: photoIndexBinding(for: profile.uid),
            decisionProgress: isTop && superLikeProgress <= abs(dragProgress) ? dragProgress : 0,
            superLikeProgress: isTop ? superLikeProgress : 0,
            sharedInterests: mySharedInterests,
            superLikedYou: viewModel.superLikedMe(profile.uid),
            onOpenProfile: { onOpenProfile(profile) }
        )
        .frame(width: size.width, height: size.height)
        .scaleEffect(scale)
        .offset(x: isTop ? dragOffset.width : 0, y: yOffset + (isTop ? dragOffset.height : 0))
        .rotationEffect(
            .degrees(isTop && !reduceMotion ? Double(dragOffset.width / 22) : 0),
            anchor: .bottom
        )
        .allowsHitTesting(isTop)
        .accessibilityHidden(!isTop)
        .gesture(dragGesture(for: profile))
        .accessibilityAction(named: "Like") { decide(.like, on: profile) }
        .accessibilityAction(named: "Super Like") { decide(.superLike, on: profile) }
        .accessibilityAction(named: "Pass") { decide(.pass, on: profile) }
        .accessibilityAction(named: "Open profile") { onOpenProfile(profile) }
        .accessibilityAction(named: "Comment") { commentTarget = profile }
    }

    private func dragGesture(for profile: DatingProfileRecord) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                let dy = value.translation.height
                dragOffset = CGSize(width: value.translation.width, height: dy < 0 ? dy * 0.8 : dy * 0.25)
                let crossed = abs(value.translation.width) > swipeThreshold
                    || (abs(value.translation.width) < swipeThreshold && -value.translation.height > swipeThreshold * 1.2)
                if crossed != pastThreshold {
                    pastThreshold = crossed
                    if crossed {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                }
            }
            .onEnded { value in
                pastThreshold = false
                let width = value.translation.width
                let flick = value.predictedEndTranslation.width
                let rise = -value.translation.height
                if abs(width) < swipeThreshold,
                   (rise > swipeThreshold * 1.2 || -value.predictedEndTranslation.height > swipeThreshold * 3) {
                    decide(.superLike, on: profile)
                } else if width > swipeThreshold || flick > swipeThreshold * 2.4 {
                    decide(.like, on: profile)
                } else if width < -swipeThreshold || flick < -swipeThreshold * 2.4 {
                    decide(.pass, on: profile)
                } else {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.68)) {
                        dragOffset = .zero
                    }
                }
            }
    }

    private func decide(_ decision: Decision, on profile: DatingProfileRecord) {
        guard !decisionInFlightIds.contains(profile.uid), !leavingIds.contains(profile.uid) else {
            return
        }
        let isLike = decision != .pass
        if isLike && !viewModel.hasDatingProfile {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) {
                dragOffset = .zero
            }
            showProfileRequired = true
            return
        }
        if decision == .superLike && viewModel.superLikesRemainingToday == 0 {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) {
                dragOffset = .zero
            }
            showSuperLikeLimit = true
            return
        }
        if isLike && viewModel.isSendingDatingLike(to: profile.uid) {
            return
        }

        decisionInFlightIds.insert(profile.uid)
        if decision == .pass {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        }
        withAnimation(.easeIn(duration: 0.22)) {
            switch decision {
            case .superLike:
                dragOffset = CGSize(width: dragOffset.width, height: -flyOutDistance * 1.4)
            case .like:
                dragOffset = CGSize(width: flyOutDistance, height: dragOffset.height + 40)
            case .pass:
                dragOffset = CGSize(width: -flyOutDistance, height: dragOffset.height + 40)
            }
        }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(230))
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                leavingIds.insert(profile.uid)
                dragOffset = .zero
            }

            switch decision {
            case .pass:
                viewModel.passDatingProfile(profile)
                leavingIds.remove(profile.uid)
            case .like, .superLike:
                // On failure the profile is still in the deck, so it slides back in.
                await viewModel.sendDatingLike(to: profile.uid, superLike: decision == .superLike)
                withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                    _ = leavingIds.remove(profile.uid)
                }
            }
            photoIndexByProfile[profile.uid] = nil
            decisionInFlightIds.remove(profile.uid)
        }
    }

    private func undo() {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) {
            _ = viewModel.undoLastDatingPass()
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func photoIndexBinding(for uid: String) -> Binding<Int> {
        Binding(
            get: { photoIndexByProfile[uid] ?? 0 },
            set: { photoIndexByProfile[uid] = $0 }
        )
    }

    private func actionBar(for top: DatingProfileRecord) -> some View {
        HStack(spacing: 14) {
            roundButton(
                systemImage: "arrow.uturn.backward",
                tint: .orange,
                diameter: 44,
                label: "Undo last pass"
            ) { undo() }
            .disabled(!viewModel.canUndoDatingPass)
            .opacity(viewModel.canUndoDatingPass ? 1 : 0.4)

            roundButton(systemImage: "xmark", tint: .red, diameter: 62, label: "Pass") {
                decide(.pass, on: top)
            }
            .disabled(decisionInFlightIds.contains(top.uid))

            roundButton(
                systemImage: "star.fill",
                tint: .blue,
                diameter: 50,
                label: "Super Like, \(viewModel.superLikesRemainingToday) left today"
            ) {
                decide(.superLike, on: top)
            }
            .overlay(alignment: .topTrailing) {
                Text("\(viewModel.superLikesRemainingToday)")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(minWidth: 18, minHeight: 18)
                    .background(Circle().fill(viewModel.superLikesRemainingToday > 0 ? Color.blue : Color.gray))
                    .offset(x: 4, y: -4)
                    .accessibilityHidden(true)
            }
            .disabled(decisionInFlightIds.contains(top.uid) || viewModel.isSendingDatingLike(to: top.uid))

            roundButton(systemImage: "heart.fill", tint: .pink, diameter: 62, label: "Like") {
                decide(.like, on: top)
            }
            .disabled(decisionInFlightIds.contains(top.uid) || viewModel.isSendingDatingLike(to: top.uid))

            roundButton(systemImage: "text.bubble.fill", tint: .purple, diameter: 44, label: "Comment") {
                guard viewModel.hasDatingProfile else {
                    showProfileRequired = true
                    return
                }
                commentTarget = top
            }
            .disabled(decisionInFlightIds.contains(top.uid) || viewModel.sendingDatingCommentIds.contains(top.uid))
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 4)
    }

    private func roundButton(
        systemImage: String,
        tint: Color,
        diameter: CGFloat,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: diameter * 0.4, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: diameter, height: diameter)
                .background(Circle().fill(Color(.systemBackground)))
                .overlay(Circle().stroke(tint.opacity(0.25), lineWidth: 1.5))
                .shadow(color: tint.opacity(0.22), radius: 10, x: 0, y: 5)
        }
        .buttonStyle(DatingPressableButtonStyle())
        .accessibilityLabel(label)
    }

    private var loadingCard: some View {
        RoundedRectangle(cornerRadius: 26, style: .continuous)
            .fill(Color(.secondarySystemGroupedBackground))
            .overlay { ProgressView("Finding people near you…") }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            Image(systemName: "heart.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(
                    LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
                )
            Text(emptyTitle)
                .font(.title3.weight(.bold))
                .multilineTextAlignment(.center)
            Text(emptySubtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            VStack(spacing: 10) {
                if !viewModel.passedDatingProfileIds.isEmpty {
                    Button {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                            viewModel.resetDatingPasses()
                        }
                    } label: {
                        Label("See people you passed", systemImage: "arrow.counterclockwise")
                            .frame(maxWidth: 260)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.pink)
                }
                if viewModel.activeDatingFilterCount > 0 {
                    Button {
                        viewModel.resetDatingFilters()
                    } label: {
                        Label("Clear filters", systemImage: "line.3.horizontal.decrease.circle")
                            .frame(maxWidth: 260)
                    }
                    .buttonStyle(.bordered)
                    .tint(.pink)
                } else {
                    Button(action: onOpenFilters) {
                        Label("Adjust filters", systemImage: "slider.horizontal.3")
                            .frame(maxWidth: 260)
                    }
                    .buttonStyle(.bordered)
                    .tint(.pink)
                }
                Button("Browse everyone as a list", action: onShowList)
                    .font(.subheadline.weight(.semibold))
                    .tint(.pink)
            }
            .padding(.top, 6)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyTitle: String {
        if viewModel.datingProfiles.isEmpty {
            return "No one here yet"
        }
        if viewModel.filteredDatingProfiles.isEmpty {
            return "No matches for these filters"
        }
        return "You're all caught up"
    }

    private var emptySubtitle: String {
        if viewModel.datingProfiles.isEmpty {
            return "Be one of the first. Share Dating Loop with friends from the share button above."
        }
        if viewModel.filteredDatingProfiles.isEmpty {
            return "Try widening your filters to see more people."
        }
        return "You've seen everyone who matches your preferences. New people join all the time, so check back soon."
    }
}

struct DatingPressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

struct DatingLoopFiltersSheet: View {
    @Bindable var viewModel: DateHubViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Search") {
                    TextField("Name, bio, or country", text: Binding(
                        get: { viewModel.datingSearchQuery },
                        set: { viewModel.updateDatingSearchQuery($0) }
                    ))
                    .autocorrectionDisabled()
                }

                Section("Show me") {
                    if viewModel.profileLookingFor == .everyone {
                        Picker("Gender", selection: Binding(
                            get: { viewModel.datingGenderFilter },
                            set: { viewModel.updateDatingGenderFilter($0) }
                        )) {
                            ForEach(BlindGenderFilter.allCases) { filter in
                                Text(filter.rawValue).tag(filter)
                            }
                        }
                        .pickerStyle(.segmented)
                    } else {
                        Text("You're seeing \(viewModel.profileLookingFor.title.lowercased()) who are also interested in someone like you. Change who you're looking for in your dating profile.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    Stepper(
                        "Youngest: \(viewModel.datingMinAge)",
                        value: Binding(
                            get: { viewModel.datingMinAge },
                            set: { viewModel.datingMinAge = min($0, viewModel.datingMaxAge) }
                        ),
                        in: DatingProfileCatalog.minimumAge...DatingProfileCatalog.maximumAge
                    )
                    Stepper(
                        viewModel.datingMaxAge >= DatingProfileCatalog.maximumAge
                            ? "Oldest: any"
                            : "Oldest: \(viewModel.datingMaxAge)",
                        value: Binding(
                            get: { viewModel.datingMaxAge },
                            set: { viewModel.datingMaxAge = max($0, viewModel.datingMinAge) }
                        ),
                        in: DatingProfileCatalog.minimumAge...DatingProfileCatalog.maximumAge
                    )
                } header: {
                    Text("Age")
                } footer: {
                    if viewModel.isDatingAgeFilterActive {
                        Text("People who haven't added their birthday yet are hidden while an age range is set.")
                    }
                }

                Section("Country") {
                    Picker("Country", selection: Binding(
                        get: { viewModel.datingCountryFilter },
                        set: { viewModel.updateDatingCountryFilter($0) }
                    )) {
                        Text("Anywhere").tag("")
                        ForEach(viewModel.datingCountryFilterOptions, id: \.self) { country in
                            Text(country).tag(country)
                        }
                    }
                }

                Section {
                    Toggle("Only people with photos", isOn: Binding(
                        get: { viewModel.datingRequiresPhotos },
                        set: { viewModel.updateDatingRequiresPhotos($0) }
                    ))
                    .tint(.pink)
                }

                Section {
                    Button("Reset filters", role: .destructive) {
                        viewModel.resetDatingFilters()
                    }
                    .disabled(viewModel.activeDatingFilterCount == 0)
                } footer: {
                    Text("\(viewModel.filteredDatingProfiles.count) people match right now.")
                }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

extension DatingProfileRecord {
    var lookingForSummary: String? {
        guard let value = DatingLookingFor(rawValue: lookingFor.uppercased()) else { return nil }
        return "Interested in \(value.title.lowercased())"
    }
}
