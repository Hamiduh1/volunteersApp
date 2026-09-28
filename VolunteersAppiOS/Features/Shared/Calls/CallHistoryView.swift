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
                callHeroCard
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }

            Section {
                VStack(alignment: .leading, spacing: 14) {
                    TextField("Search name, status, type", text: $viewModel.query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.white.opacity(0.14), lineWidth: 1)
                        )

                    Picker("Filter", selection: $viewModel.selectedFilter) {
                        ForEach(CallHistoryFilter.allCases) { filter in
                            Text(filter.title).tag(filter)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("Direction", selection: $viewModel.directionFilter) {
                        ForEach(CallDirectionFilter.allCases) { filter in
                            Text(filter.title).tag(filter)
                        }
                    }
                    .pickerStyle(.menu)

                    HStack(spacing: 10) {
                        Label("Missed \(viewModel.missedCount)", systemImage: "phone.down.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.red.opacity(0.12))
                            )

                        Spacer(minLength: 0)

                        Text("Showing \(viewModel.displayedCallGroups.count) of \(viewModel.filteredCallGroups.count) call entries")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(.ultraThinMaterial)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.red.opacity(0.14), lineWidth: 1)
                )
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }

            if let status = viewModel.statusMessage, !status.isEmpty {
                Section {
                    statusBanner(status)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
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
                    .padding(.vertical, 4)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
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
        .listStyle(.insetGrouped)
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
            onRedial: {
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
            },
            onOpenChat: hasChatId ? {
                callActions.routeToConversation = ConversationRoute(id: chatId)
            } : nil,
            onDelete: {
                Task { await viewModel.deleteCallGroup(group, user: user) }
            }
        )
    }

    private var callHeroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Label("Call Timeline", systemImage: "phone.arrow.up.right.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.red.opacity(0.12))
                        )

                    Text("Recent voice and video activity")
                        .font(.title3.weight(.semibold))

                    Text("Keep an eye on missed calls, redial quickly, and reopen the related conversation.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                ZStack {
                    Circle()
                        .fill(Color.red.opacity(0.12))
                        .frame(width: 46, height: 46)
                    Image(systemName: "phone.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.red)
                }
            }

            HStack(spacing: 8) {
                metricPill(value: "\(viewModel.callLogs.count)", label: "Calls", tint: .blue)
                metricPill(value: "\(viewModel.missedCount)", label: "Missed", tint: .red)
                metricPill(value: "\(viewModel.displayedCallGroups.count)", label: "Visible", tint: .indigo)
            }
        }
        .padding(14)
        .background(
            LinearGradient(
                colors: [
                    Color.red.opacity(0.12),
                    Color.indigo.opacity(0.08)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.red.opacity(0.16), lineWidth: 1)
        )
    }

    private func metricPill(value: String, label: String, tint: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(tint)
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tint.opacity(0.9))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(tint.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(tint.opacity(0.20), lineWidth: 1)
        )
    }

    private func statusBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "waveform.path.ecg")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.red)
                .frame(width: 28, height: 28)
                .background(
                    Circle()
                        .fill(Color.red.opacity(0.12))
                )

            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.red.opacity(0.14), lineWidth: 1)
        )
    }
}
