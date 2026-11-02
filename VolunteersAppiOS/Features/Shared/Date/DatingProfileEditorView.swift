import SwiftUI
import Photos
import PhotosUI

struct DatingProfileEditorView: View {
    @Bindable var viewModel: DateHubViewModel
    @Binding var photoItems: [PhotosPickerItem]
    let previewImages: [UIImage]
    let onSave: () -> Void
    let onRequireAge: () -> Void
    let onDeleteConfirm: () -> Void

    @State private var showCardPreview = false
    @State private var previewPhotoIndex = 0
    @State private var showInterestPicker = false

    private let maxPhotos = DateHubViewModel.datingLoopMaxPhotoCount
    private let slotColumns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)

    private var usedPhotoSlots: Int {
        viewModel.existingDatingImageUrls.count + previewImages.count
    }

    private var remainingPhotoSlots: Int {
        max(0, maxPhotos - usedPhotoSlots)
    }

    var body: some View {
        Section("Dating Profile") {
            DateHubSharedViews.loopContentCard(tint: .pink) {
                DatingProfileCompletenessRing(completeness: viewModel.datingProfileCompleteness)
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)

            DateHubSharedViews.loopContentCard(tint: .pink) {
                Text("Profile Basics")
                    .font(.subheadline.weight(.semibold))
                TextField("Name", text: $viewModel.profileName)
                    .textFieldStyle(.roundedBorder)
                birthdayField
                TextField("Bio", text: $viewModel.profileBio, axis: .vertical)
                    .lineLimit(2...5)
                    .textFieldStyle(.roundedBorder)
                TextField("Phone", text: $viewModel.profilePhone)
                    .keyboardType(.phonePad)
                    .textFieldStyle(.roundedBorder)
                CountrySelectionField(
                    title: "Country",
                    selection: $viewModel.profileCountry,
                    options: CountryDirectory.globalCountries,
                    searchPrompt: "Search all countries"
                )
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)

            DateHubSharedViews.loopContentCard(tint: .indigo) {
                Text("Preferences")
                    .font(.subheadline.weight(.semibold))
                Picker("Gender", selection: $viewModel.profileGender) {
                    ForEach(DatingGender.allCases) { gender in
                        Text(gender.title).tag(gender)
                    }
                }
                Picker("Looking For", selection: $viewModel.profileLookingFor) {
                    ForEach(DatingLookingFor.allCases) { lookingFor in
                        Text(lookingFor.title).tag(lookingFor)
                    }
                }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)

            DateHubSharedViews.loopContentCard(tint: .pink) {
                Text("What you're looking for")
                    .font(.subheadline.weight(.semibold))
                Picker("Relationship goal", selection: $viewModel.profileRelationshipGoal) {
                    Text("Not set").tag(DatingRelationshipGoal?.none)
                    ForEach(DatingRelationshipGoal.allCases) { goal in
                        Text("\(goal.emoji) \(goal.title)").tag(Optional(goal))
                    }
                }

                Divider()

                HStack {
                    Text("Interests")
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                    Button(viewModel.profileInterests.isEmpty ? "Add" : "Edit") {
                        showInterestPicker = true
                    }
                    .buttonStyle(.borderless)
                    .tint(.pink)
                }
                if viewModel.profileInterests.isEmpty {
                    Text("Pick up to \(DatingProfileCatalog.maxInterests) things you love so people have something to talk about.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    DatingChipFlowLayout {
                        ForEach(viewModel.profileInterests, id: \.self) { interest in
                            DatingInterestChip(title: interest, isSelected: true)
                        }
                    }
                }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)
            .sheet(isPresented: $showInterestPicker) {
                DatingInterestPickerSheet(viewModel: viewModel)
            }

            DateHubSharedViews.loopContentCard(tint: .purple) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Prompts")
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                    Text("\(viewModel.profilePrompts.count)/\(DatingProfileCatalog.maxPrompts)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Text("Answers show between your photos and make it easy to start a conversation.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(viewModel.profilePrompts) { prompt in
                    promptEditor(prompt)
                }

                if viewModel.profilePrompts.count < DatingProfileCatalog.maxPrompts {
                    Menu {
                        ForEach(unusedPromptQuestions, id: \.self) { question in
                            Button(question) {
                                withAnimation(.snappy) { viewModel.addDatingPrompt(question: question) }
                            }
                        }
                    } label: {
                        Label("Add a prompt", systemImage: "plus.bubble")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(.purple)
                }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)

            DateHubSharedViews.loopContentCard(tint: .indigo) {
                Text("Work & education")
                    .font(.subheadline.weight(.semibold))
                TextField("Job title (optional)", text: limited($viewModel.profileJobTitle))
                    .textFieldStyle(.roundedBorder)
                TextField("School (optional)", text: limited($viewModel.profileSchool))
                    .textFieldStyle(.roundedBorder)
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)

            DateHubSharedViews.loopContentCard(tint: .pink) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Your photos")
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                    Text("\(usedPhotoSlots)/\(maxPhotos)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Text("Your first photo is the one people see first. Drag photos to reorder, or press and hold one for more options.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                photoSlotGrid

                Button {
                    previewPhotoIndex = 0
                    showCardPreview = true
                } label: {
                    Label("Preview your card", systemImage: "eye")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.pink)
            }
            .sheet(isPresented: $showCardPreview) {
                cardPreviewSheet
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)

            DateHubSharedViews.loopContentCard(tint: .pink) {
                if let progress = viewModel.profileSaveUploadProgress, progress.total > 0 {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Uploading photos \(progress.completed)/\(progress.total)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ProgressView(value: Double(progress.completed), total: Double(progress.total))
                    }
                }

                Button(viewModel.isLoading ? "Saving..." : (viewModel.hasDatingProfile ? "Update Dating Profile" : "Create Dating Profile")) {
                    switch viewModel.gateDatingLoopFlow() {
                    case .proceed:
                        onSave()
                    case .requireAge:
                        if let birthDate = viewModel.profileBirthDate,
                           DatingProfileCatalog.age(from: birthDate) >= DatingProfileCatalog.minimumAge {
                            viewModel.verifyAge(DatingProfileCatalog.age(from: birthDate))
                            onSave()
                        } else {
                            onRequireAge()
                        }
                    case .requirePreferences:
                        break
                    case .accessDenied:
                        viewModel.errorMessage = viewModel.datingAccessDeniedMessage
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.pink)

                if viewModel.hasDatingProfile {
                    Button("Delete Dating Profile", role: .destructive, action: onDeleteConfirm)
                        .buttonStyle(.bordered)
                        .disabled(viewModel.isLoading)
                }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private var birthdayField: some View {
        if let accountBirthDate = viewModel.accountBirthDate {
            LabeledContent("Birthday", value: accountBirthDate.formatted(date: .abbreviated, time: .omitted))
            Text("Only your age (\(DatingProfileCatalog.age(from: accountBirthDate))) is shown on your profile. Your account birthday stays private.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if let birthDate = viewModel.profileBirthDate {
            DatePicker(
                "Birthday",
                selection: Binding(
                    get: { birthDate },
                    set: { viewModel.profileBirthDate = $0 }
                ),
                in: DatingProfileCatalog.earliestAllowedBirthDate...DatingProfileCatalog.latestAllowedBirthDate,
                displayedComponents: .date
            )
            Text("Only your age (\(DatingProfileCatalog.age(from: birthDate))) is shown. Your birthday stays private.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            Button {
                viewModel.profileBirthDate = DatingProfileCatalog.defaultBirthDate
            } label: {
                Label("Add your birthday (required)", systemImage: "birthday.cake")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.bordered)
            .tint(.pink)
        }
    }

    private var unusedPromptQuestions: [String] {
        let used = Set(viewModel.profilePrompts.map(\.question))
        return DatingProfileCatalog.promptQuestions.filter { !used.contains($0) }
    }

    private func promptEditor(_ prompt: DatingPrompt) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Text(prompt.question)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.purple)
                Spacer(minLength: 0)
                Button {
                    withAnimation(.snappy) { viewModel.removeDatingPrompt(question: prompt.question) }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove prompt")
            }
            TextField("Your answer", text: promptAnswerBinding(for: prompt.question), axis: .vertical)
                .lineLimit(2...4)
                .textFieldStyle(.roundedBorder)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.purple.opacity(0.06))
        )
    }

    private func promptAnswerBinding(for question: String) -> Binding<String> {
        Binding(
            get: { viewModel.profilePrompts.first(where: { $0.question == question })?.answer ?? "" },
            set: { newValue in
                guard let index = viewModel.profilePrompts.firstIndex(where: { $0.question == question }) else { return }
                viewModel.profilePrompts[index].answer = String(newValue.prefix(DatingProfileCatalog.maxPromptAnswerLength))
            }
        )
    }

    private func limited(_ binding: Binding<String>) -> Binding<String> {
        Binding(
            get: { binding.wrappedValue },
            set: { binding.wrappedValue = String($0.prefix(DatingProfileCatalog.maxShortFieldLength)) }
        )
    }

    private var photoSlotGrid: some View {
        let existing = viewModel.existingDatingImageUrls

        return LazyVGrid(columns: slotColumns, spacing: 8) {
            ForEach(Array(existing.enumerated()), id: \.element) { index, url in
                existingPhotoSlot(url: url, index: index, total: existing.count)
            }
            ForEach(Array(previewImages.enumerated()), id: \.offset) { index, image in
                pendingPhotoSlot(image: image, index: index)
            }
            if remainingPhotoSlots > 0 {
                ForEach(0..<remainingPhotoSlots, id: \.self) { slot in
                    addPhotoSlot(isFirstEmpty: slot == 0)
                }
            }
        }
    }

    private func slotFrame<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        Color.clear
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .overlay { content() }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func existingPhotoSlot(url: String, index: Int, total: Int) -> some View {
        slotFrame {
            DateHubCachedRemoteImage(
                urlString: url,
                contentMode: .fill,
                accessibilityLabel: index == 0 ? "Main profile photo" : "Profile photo \(index + 1)"
            )
        }
        .overlay(alignment: .topLeading) {
            if index == 0 {
                slotBadge("Main", tint: .pink)
            }
        }
        .overlay(alignment: .topTrailing) {
            removeButton(label: "Remove photo \(index + 1)") {
                withAnimation(.snappy) { viewModel.removeExistingDatingPhoto(at: index) }
            }
        }
        .draggable(url) {
            DateHubCachedRemoteImage(urlString: url, contentMode: .fill)
                .frame(width: 72, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .dropDestination(for: String.self) { items, _ in
            guard let dragged = items.first,
                  let from = viewModel.existingDatingImageUrls.firstIndex(of: dragged),
                  from != index else { return false }
            withAnimation(.snappy) {
                viewModel.moveExistingDatingPhoto(
                    from: IndexSet(integer: from),
                    to: index > from ? index + 1 : index
                )
            }
            UISelectionFeedbackGenerator().selectionChanged()
            return true
        }
        .contextMenu {
            if index > 0 {
                Button {
                    withAnimation(.snappy) {
                        viewModel.moveExistingDatingPhoto(from: IndexSet(integer: index), to: 0)
                    }
                } label: {
                    Label("Make main photo", systemImage: "star")
                }
                Button {
                    withAnimation(.snappy) {
                        viewModel.moveExistingDatingPhoto(from: IndexSet(integer: index), to: index - 1)
                    }
                } label: {
                    Label("Move earlier", systemImage: "arrow.left")
                }
            }
            if index < total - 1 {
                Button {
                    withAnimation(.snappy) {
                        viewModel.moveExistingDatingPhoto(from: IndexSet(integer: index), to: index + 2)
                    }
                } label: {
                    Label("Move later", systemImage: "arrow.right")
                }
            }
            Button(role: .destructive) {
                withAnimation(.snappy) { viewModel.removeExistingDatingPhoto(at: index) }
            } label: {
                Label("Remove", systemImage: "trash")
            }
        }
    }

    private func pendingPhotoSlot(image: UIImage, index: Int) -> some View {
        slotFrame {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .accessibilityLabel("New photo \(index + 1), not saved yet")
        }
        .overlay(alignment: .topLeading) {
            if viewModel.existingDatingImageUrls.isEmpty && index == 0 {
                slotBadge("Main", tint: .pink)
            } else {
                slotBadge("New", tint: .orange)
            }
        }
        .overlay(alignment: .topTrailing) {
            removeButton(label: "Remove new photo \(index + 1)") {
                guard photoItems.indices.contains(index) else { return }
                photoItems.remove(at: index)
            }
        }
    }

    private func addPhotoSlot(isFirstEmpty: Bool) -> some View {
        PhotosPicker(
            selection: $photoItems,
            maxSelectionCount: max(1, maxPhotos - viewModel.existingDatingImageUrls.count),
            selectionBehavior: .ordered,
            matching: .images,
            photoLibrary: .shared()
        ) {
            slotFrame {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.pink.opacity(isFirstEmpty ? 0.1 : 0.05))
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            Color.pink.opacity(0.45),
                            style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                        )
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.pink.opacity(isFirstEmpty ? 1 : 0.5))
                }
            }
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Add photos")
    }

    private func slotBadge(_ title: String, tint: Color) -> some View {
        Text(title)
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(tint))
            .padding(6)
    }

    private func removeButton(label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill")
                .font(.title3)
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .black.opacity(0.55))
        }
        .buttonStyle(.borderless)
        .padding(4)
        .accessibilityLabel(label)
    }

    private var previewProfile: DatingProfileRecord {
        let uid = viewModel.myDatingProfile?.uid ?? "preview"
        return DatingProfileRecord(
            id: uid,
            uid: uid,
            name: viewModel.profileName,
            bio: viewModel.profileBio,
            gender: viewModel.profileGender.rawValue,
            lookingFor: viewModel.profileLookingFor.rawValue,
            phone: "",
            country: viewModel.profileCountry,
            imageUrls: viewModel.existingDatingImageUrls,
            createdAt: viewModel.myDatingProfile?.createdAt,
            age: viewModel.profileBirthDate.map { DatingProfileCatalog.age(from: $0) },
            relationshipGoal: viewModel.profileRelationshipGoal?.rawValue ?? "",
            interests: viewModel.profileInterests,
            prompts: viewModel.profilePrompts,
            jobTitle: viewModel.profileJobTitle,
            school: viewModel.profileSchool
        )
    }

    private var cardPreviewSheet: some View {
        NavigationStack {
            VStack(spacing: 12) {
                DatingSwipeCard(
                    profile: previewProfile,
                    photoIndex: $previewPhotoIndex,
                    onOpenProfile: {}
                )
                if !previewImages.isEmpty {
                    Text("New photos appear on your card after you save.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .navigationTitle("How others see you")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showCardPreview = false }
                }
            }
        }
    }
}
