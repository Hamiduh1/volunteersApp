import SwiftUI
import FirebaseCore

struct CallHistoryView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = CallHistoryViewModel()
    // Reuse the inbox call launcher so redials receive the same access, block, and active-call checks.
    @StateObject private var callActions = ConversationsListViewModel()

    var body: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search calls", text: $viewModel.query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                HStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(CallHistoryFilter.allCases) { filter in
                                callFilterChip(filter)
                            }
                        }
                    }

                    Menu {
                        Picker("Direction", selection: $viewModel.directionFilter) {
                            ForEach(CallDirectionFilter.allCases) { filter in
                                Text(filter.title).tag(filter)
                            }
                        }
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                            .font(.body.weight(.semibold))
                            .frame(width: 34, height: 34)
                            .background(Color(.secondarySystemGroupedBackground), in: Circle())
                    }
                    .accessibilityLabel("Direction filter: \(viewModel.directionFilter.title)")
                }
                .listRowSeparator(.hidden)
            }

            if viewModel.isLoading && viewModel.filteredCallLogs.isEmpty {
                Section {
                    ProgressView("Loading call history...")
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            } else if viewModel.filteredCallLogs.isEmpty {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "phone.fill")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.red)
                            .frame(width: 54, height: 54)
                            .background(
                                Circle()
                                    .fill(Color.red.opacity(0.12))
                            )
                        Text("No call records yet.")
                            .font(.headline.weight(.semibold))
                        Text("Voice and video activity will appear here as soon as you connect.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, minHeight: 170)
                    .padding(.vertical, 10)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
            } else {
                ForEach(viewModel.displayedCallGroups) { group in
                    callHistoryRow(group)
                        .padding(.vertical, 2)
                        .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 16))
                }

                if viewModel.hasMoreCallLogs {
                    Button {
                        viewModel.showMoreCalls()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "ellipsis.circle.fill")
                            Text("Show \(min(viewModel.remainingCallLogCount, CallHistoryViewModel.pageSize)) more")
                            Spacer()
                            Text("\(viewModel.filteredCallGroups.count) total")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color(.systemBackground).ignoresSafeArea())
        .listStyle(.plain)
        .navigationTitle("Calls")
        .task { await viewModel.refresh(user: user) }
        .refreshable { await viewModel.refresh(user: user) }
        .navigationDestination(item: $callActions.routeToConversation) { route in
            ConversationDetailView(user: user, conversationId: route.id)
        }
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil || callActions.errorMessage != nil },
            set: {
                if !$0 {
                    viewModel.errorMessage = nil
                    callActions.errorMessage = nil
                }
            }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? callActions.errorMessage ?? "Unknown error")
        }
    }

    @ViewBuilder
    private func callHistoryRow(_ group: CallHistoryDisplayGroup) -> some View {
        let call = group.representative
        let isVideo = (call.type ?? call.callType ?? "").lowercased() == "video"
        let isGroup = call.isGroupCall ?? call.isGroup ?? false
        let chatId = call.chatId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasChatId = !chatId.isEmpty
        let hasPeerUid = !(call.peerUid?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let canRedial = hasChatId || (!isGroup && hasPeerUid)

        CallActivityCard(
            call: call,
            missedCallCount: group.missedCallCount,
            canRedial: canRedial,
            isRedialLoading: callActions.isInitiatingCallRedial(
                call: call,
                isVideo: isVideo,
                redialSourceId: group.id
            ),
            isDeleting: viewModel.isDeletingCallGroup(group),
            onRedial: canRedial ? {
                Task {
                    await callActions.startCallFromLog(
                        conversationId: call.chatId,
                        peerUid: call.peerUid,
                        peerName: call.peerName ?? call.groupName,
                        user: user,
                        isVideo: isVideo,
                        redialSourceId: group.id
                    )
                }
            } : nil,
            onOpenChat: hasChatId ? {
                callActions.routeToConversation = ConversationRoute(id: chatId)
            } : nil,
            onDelete: {
                Task { await viewModel.deleteCallGroup(group, user: user) }
            }
        )
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                Task { await viewModel.deleteCallGroup(group, user: user) }
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .disabled(viewModel.isDeletingCallGroup(group))
        }
    }

    private func callFilterChip(_ filter: CallHistoryFilter) -> some View {
        let isSelected = viewModel.selectedFilter == filter
        let label = filter == .missed && viewModel.missedCount > 0
            ? "Missed \(viewModel.missedCount)"
            : filter.title

        return Button {
            viewModel.selectedFilter = filter
        } label: {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(
                    Capsule(style: .continuous)
                        .fill(isSelected ? Color.accentColor : Color(.secondarySystemGroupedBackground))
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label) calls")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
