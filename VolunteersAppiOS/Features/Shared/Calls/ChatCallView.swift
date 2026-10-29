import SwiftUI
import Combine
import FirebaseCore
import FirebaseFirestore

#if canImport(AgoraRtcKit)
import AgoraRtcKit
#endif

struct ChatCallDescriptor: Identifiable, Equatable {
    let id: String
    let chatId: String
    let channelName: String
    let callType: String // "audio" | "video"
    let peerName: String
    let callerId: String
    let receiverAppearsOnline: Bool
    let pushReachabilityWarning: String?

    var isVideo: Bool { callType.lowercased() == "video" }

    init(
        id: String,
        chatId: String,
        channelName: String,
        callType: String,
        peerName: String,
        callerId: String,
        receiverAppearsOnline: Bool = true,
        pushReachabilityWarning: String? = nil
    ) {
        self.id = id
        self.chatId = chatId
        self.channelName = channelName
        self.callType = callType
        self.peerName = peerName
        self.callerId = callerId
        self.receiverAppearsOnline = receiverAppearsOnline
        self.pushReachabilityWarning = pushReachabilityWarning
    }
}

struct ChatCallView: View {
    let user: AppSessionUser
    let call: ChatCallDescriptor
    let isMinimized: Bool
    let onMinimize: () -> Void
    let onExpand: () -> Void
    @StateObject private var viewModel = ChatCallViewModel()
    @State private var isLocalVideoPrimary = false
    @State private var compactCenter: CGPoint?
    @State private var compactTapSuppressedUntil = Date.distantPast
    @GestureState private var compactDragTranslation: CGSize = .zero
    @State private var videoPreviewCenter: CGPoint?
    @State private var videoPreviewTapSuppressedUntil = Date.distantPast
    @GestureState private var videoPreviewDragTranslation: CGSize = .zero

    var body: some View {
        ZStack {
            if isMinimized {
                compactCallOverlay
            } else {
                fullScreenCall
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.88), value: isMinimized)
        .onAppear {
            viewModel.beginKeepingDeviceAwake()
        }
        .task {
            await viewModel.join(call: call, user: user)
        }
        .onDisappear {
            viewModel.leave()
            ActiveCallCoordinator.shared.dismissIfMatching(callId: call.id)
            viewModel.endKeepingDeviceAwake()
        }
        .onChange(of: viewModel.shouldDismiss) { _, shouldDismiss in
            if shouldDismiss {
                ActiveCallCoordinator.shared.dismissIfMatching(callId: call.id)
            }
        }
        .alert("Call Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("End Call", role: .destructive) {
                Task { await endAndDismissCall() }
            }
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
    }

    /// The session can move between voice and video after it has connected.
    private var isVideoPresentation: Bool {
        viewModel.hasResolvedMediaMode ? viewModel.isVideoMode : call.isVideo
    }

    private var fullScreenCall: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()

            Group {
                if isVideoPresentation {
                    videoSurface
                } else {
                    audioSurface
                }
            }

            VStack(spacing: 0) {
                header
                    .padding(.top, 12)
                    .padding(.horizontal, 16)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(spacing: 0) {
                controls
                    .padding(.horizontal, 12)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
                    .frame(maxWidth: .infinity)
                    .background(
                        LinearGradient(
                            colors: [Color.black.opacity(0), Color.black.opacity(0.55)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .ignoresSafeArea(edges: .bottom)
                    )
                    .safeAreaPadding(.bottom, 6)
            }
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            HStack {
                Spacer()
                Button(action: onMinimize) {
                    Label("Back to app", systemImage: "chevron.down")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 13)
                        .frame(height: 42)
                        .background(Capsule().fill(Color.black.opacity(0.38)))
                }
                .accessibilityLabel("Minimize call")
                .accessibilityHint("Keep the call active while you use the app.")
            }

            HStack(spacing: 8) {
                callStatusChip(
                    title: isVideoPresentation ? "Video" : "Voice",
                    icon: isVideoPresentation ? "video.fill" : "phone.fill",
                    tint: .yellow
                )
                callStatusChip(
                    title: viewModel.connectionStatusTitle,
                    icon: viewModel.isRemotelyConnected ? "waveform.path.ecg" : "dot.radiowaves.left.and.right",
                    tint: viewModel.isRemotelyConnected ? .green : .blue
                )
            }

            Text(call.peerName)
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.45), radius: 6, x: 0, y: 2)

            Text(viewModel.statusText)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.88))
                .shadow(color: .black.opacity(0.35), radius: 4, x: 0, y: 1)

            if let warning = call.pushReachabilityWarning?.trimmingCharacters(in: .whitespacesAndNewlines),
               !warning.isEmpty,
               viewModel.isOutgoingCall {
                Text(warning)
                    .font(.caption2)
                    .foregroundStyle(.orange.opacity(0.95))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .background(.ultraThinMaterial.opacity(0.35), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var compactCallOverlay: some View {
        GeometryReader { proxy in
            let bubbleSize = compactBubbleSize
            let restingCenter = compactCenter ?? defaultCompactCenter(
                in: proxy.size,
                safeAreaInsets: proxy.safeAreaInsets,
                bubbleSize: bubbleSize
            )
            let displayedCenter = clampedCompactCenter(
                CGPoint(
                    x: restingCenter.x + compactDragTranslation.width,
                    y: restingCenter.y + compactDragTranslation.height
                ),
                in: proxy.size,
                safeAreaInsets: proxy.safeAreaInsets,
                bubbleSize: bubbleSize
            )

            compactCallBubble
                .frame(width: bubbleSize.width, height: bubbleSize.height)
                .position(displayedCenter)
                .gesture(
                    DragGesture(minimumDistance: 4)
                        .updating($compactDragTranslation) { value, state, _ in
                            state = value.translation
                        }
                        .onEnded { value in
                            let didMove = max(
                                abs(value.translation.width),
                                abs(value.translation.height)
                            ) >= 8
                            if didMove {
                                compactTapSuppressedUntil = Date().addingTimeInterval(0.25)
                            }
                            compactCenter = clampedCompactCenter(
                                CGPoint(
                                    x: restingCenter.x + value.translation.width,
                                    y: restingCenter.y + value.translation.height
                                ),
                                in: proxy.size,
                                safeAreaInsets: proxy.safeAreaInsets,
                                bubbleSize: bubbleSize
                            )
                        }
                )
        }
        .transition(.scale(scale: 0.82, anchor: .topTrailing).combined(with: .opacity))
    }

    private var compactCallBubble: some View {
        ZStack {
            if isVideoPresentation {
#if canImport(AgoraRtcKit)
                CallCanvasHost(sourceView: compactVideoView)
                    .background(Color.black)
#else
                Color.black
                Image(systemName: "video.slash.fill")
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.8))
#endif
            } else {
                LinearGradient(
                    colors: [Color.indigo, Color.blue.opacity(0.82)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                HStack(spacing: 12) {
                    Text(peerInitials(call.peerName))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                        .background(Circle().fill(Color.white.opacity(0.18)))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(call.peerName)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(viewModel.connectionStatusTitle)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.78))
                    }
                    .foregroundStyle(.white)

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.trailing, 42)
            }

            VStack {
                HStack {
                    Spacer()
                    Button(role: .destructive) {
                        Task { await endAndDismissCall() }
                    } label: {
                        Image(systemName: "phone.down.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Color.red))
                    }
                    .accessibilityLabel("End call")
                }
                Spacer()

                if isVideoPresentation {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(call.peerName)
                                .font(.caption.weight(.bold))
                                .lineLimit(1)
                            Text(viewModel.connectionStatusTitle)
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.78))
                        }
                        .foregroundStyle(.white)
                        Spacer()
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                    }
                    .padding(9)
                    .background(
                        LinearGradient(
                            colors: [.clear, .black.opacity(0.78)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }
            }
            .padding(isVideoPresentation ? 8 : 6)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.white.opacity(0.28), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.38), radius: 14, x: 0, y: 7)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture {
            guard Date() >= compactTapSuppressedUntil else { return }
            onExpand()
        }
        .accessibilityHint("Drag to move. Tap to return to the full call.")
        .accessibilityAction(named: "Expand Call", onExpand)
    }

    private var compactBubbleSize: CGSize {
        isVideoPresentation ? CGSize(width: 168, height: 224) : CGSize(width: 250, height: 88)
    }

#if canImport(AgoraRtcKit)
    private var compactVideoView: UIView {
        if viewModel.isRemotelyConnected {
            return viewModel.remoteVideoView
        }
        return viewModel.shouldShowLocalPreview ? viewModel.localVideoView : viewModel.remoteVideoView
    }
#endif

    private func defaultCompactCenter(
        in containerSize: CGSize,
        safeAreaInsets: EdgeInsets,
        bubbleSize: CGSize
    ) -> CGPoint {
        CGPoint(
            x: containerSize.width - bubbleSize.width / 2 - 14,
            y: safeAreaInsets.top + bubbleSize.height / 2 + 14
        )
    }

    private func clampedCompactCenter(
        _ proposed: CGPoint,
        in containerSize: CGSize,
        safeAreaInsets: EdgeInsets,
        bubbleSize: CGSize
    ) -> CGPoint {
        let margin: CGFloat = 10
        let minX = bubbleSize.width / 2 + margin
        let maxX = max(minX, containerSize.width - bubbleSize.width / 2 - margin)
        let minY = safeAreaInsets.top + bubbleSize.height / 2 + margin
        let maxY = max(
            minY,
            containerSize.height - safeAreaInsets.bottom - bubbleSize.height / 2 - margin
        )
        return CGPoint(
            x: min(max(proposed.x, minX), maxX),
            y: min(max(proposed.y, minY), maxY)
        )
    }

    private func defaultVideoPreviewCenter(
        in containerSize: CGSize,
        previewSize: CGSize,
        bottomPadding: CGFloat
    ) -> CGPoint {
        CGPoint(
            x: containerSize.width - previewSize.width / 2 - 12,
            y: containerSize.height - previewSize.height / 2 - bottomPadding
        )
    }

    private func clampedVideoPreviewCenter(
        _ proposed: CGPoint,
        in containerSize: CGSize,
        previewSize: CGSize
    ) -> CGPoint {
        let margin: CGFloat = 12
        let minX = previewSize.width / 2 + margin
        let maxX = max(minX, containerSize.width - previewSize.width / 2 - margin)
        let minY = previewSize.height / 2 + margin
        let maxY = max(minY, containerSize.height - previewSize.height / 2 - margin)
        return CGPoint(
            x: min(max(proposed.x, minX), maxX),
            y: min(max(proposed.y, minY), maxY)
        )
    }

    @ViewBuilder
    private var audioSurface: some View {
        VStack(spacing: 24) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.teal.opacity(0.55), Color.blue.opacity(0.45)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 120, height: 120)
                    .overlay(
                        Circle()
                            .stroke(Color.white.opacity(0.22), lineWidth: 2)
                    )
                Text(peerInitials(call.peerName))
                    .font(.system(size: 44, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)

            Image(systemName: "phone.fill")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(.white.opacity(0.75))

            VStack(spacing: 8) {
                Text("Voice call")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.78))

                Text(viewModel.callPhaseSubtitle)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.64))
            }
            .multilineTextAlignment(.center)
        }
    }

    private func peerInitials(_ name: String) -> String {
        let parts = name.split(separator: " ").filter { !$0.isEmpty }
        if parts.count >= 2 {
            return "\(parts[0].prefix(1))\(parts[1].prefix(1))".uppercased()
        }
        if let first = parts.first {
            let s = String(first)
            return String(s.prefix(2)).uppercased()
        }
        return "?"
    }

    @ViewBuilder
    private var videoSurface: some View {
#if canImport(AgoraRtcKit)
        GeometryReader { proxy in
            let previewWidth = max(88, min(126, proxy.size.width * 0.28))
            let previewHeight = previewWidth * 1.36
            let previewSize = CGSize(width: previewWidth, height: previewHeight)
            let bottomPadding = max(82, min(112, proxy.size.height * 0.16))
            let canSwapLayout = viewModel.isRemotelyConnected && viewModel.shouldShowLocalPreview
            let restingPreviewCenter = videoPreviewCenter ?? defaultVideoPreviewCenter(
                in: proxy.size,
                previewSize: previewSize,
                bottomPadding: bottomPadding
            )
            let displayedPreviewCenter = clampedVideoPreviewCenter(
                CGPoint(
                    x: restingPreviewCenter.x + videoPreviewDragTranslation.width,
                    y: restingPreviewCenter.y + videoPreviewDragTranslation.height
                ),
                in: proxy.size,
                previewSize: previewSize
            )

            ZStack {
                Button {
                    guard canSwapLayout else { return }
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        isLocalVideoPrimary.toggle()
                    }
                } label: {
                    CallCanvasHost(sourceView: primaryVideoView)
                        .ignoresSafeArea()
                }
                .buttonStyle(.plain)
                .disabled(!canSwapLayout)
                .accessibilityLabel(canSwapLayout ? "Main video. Double tap to swap views." : "Main video")

                if canSwapLayout {
                    ZStack(alignment: .topLeading) {
                        CallCanvasHost(sourceView: secondaryVideoView)
                            .frame(width: previewWidth, height: previewHeight)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(Color.white.opacity(0.18), lineWidth: 1)
                            )

                        Text(isLocalVideoPrimary ? call.peerName : "You")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.black.opacity(0.48))
                            )
                            .padding(8)
                    }
                    .frame(width: previewWidth, height: previewHeight)
                    .position(displayedPreviewCenter)
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .gesture(
                        DragGesture(minimumDistance: 4)
                            .updating($videoPreviewDragTranslation) { value, state, _ in
                                state = value.translation
                            }
                            .onEnded { value in
                                let didMove = max(
                                    abs(value.translation.width),
                                    abs(value.translation.height)
                                ) >= 8
                                if didMove {
                                    videoPreviewTapSuppressedUntil = Date().addingTimeInterval(0.25)
                                }
                                videoPreviewCenter = clampedVideoPreviewCenter(
                                    CGPoint(
                                        x: restingPreviewCenter.x + value.translation.width,
                                        y: restingPreviewCenter.y + value.translation.height
                                    ),
                                    in: proxy.size,
                                    previewSize: previewSize
                                )
                            }
                    )
                    .onTapGesture {
                        guard Date() >= videoPreviewTapSuppressedUntil else { return }
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            isLocalVideoPrimary.toggle()
                        }
                    }
                    .accessibilityLabel(
                        isLocalVideoPrimary
                            ? "Show \(call.peerName) full screen"
                            : "Show your video full screen"
                    )
                    .accessibilityHint("Drag to move the small video. Double tap to swap which video fills the screen.")
                }
            }
        }
        .onChange(of: viewModel.isRemotelyConnected) { _, isConnected in
            guard !isConnected else { return }
            isLocalVideoPrimary = false
        }
#else
        VStack(spacing: 10) {
            Image(systemName: "video.slash.fill")
                .font(.system(size: 46, weight: .bold))
                .foregroundStyle(.white.opacity(0.85))
            Text("Agora SDK is not linked.")
                .foregroundStyle(.white.opacity(0.8))
        }
#endif
    }

#if canImport(AgoraRtcKit)
    private var primaryVideoView: UIView {
        if !viewModel.isRemotelyConnected {
            return viewModel.shouldShowLocalPreview ? viewModel.localVideoView : viewModel.remoteVideoView
        }
        return isLocalVideoPrimary ? viewModel.localVideoView : viewModel.remoteVideoView
    }

    private var secondaryVideoView: UIView {
        isLocalVideoPrimary ? viewModel.remoteVideoView : viewModel.localVideoView
    }
#endif

    private var controls: some View {
        HStack(spacing: 12) {
            Button {
                viewModel.toggleMic()
            } label: {
                controlPill(icon: viewModel.micIcon, tint: viewModel.micEnabled ? .white : .red)
            }
            .disabled(!viewModel.isJoined)
            .accessibilityLabel(viewModel.micEnabled ? "Mute microphone" : "Unmute microphone")
            .accessibilityHint("Controls whether others can hear you. Enabled after the call connects.")

            #if canImport(AgoraRtcKit)
            if !isVideoPresentation {
                Button {
                    viewModel.toggleSpeakerRoute()
                } label: {
                    controlPill(
                        icon: viewModel.speakerRouteEnabled ? "speaker.wave.3.fill" : "speaker.slash.fill",
                        tint: viewModel.speakerRouteEnabled ? .white : .white.opacity(0.55)
                    )
                }
                .disabled(!viewModel.isJoined)
                .accessibilityLabel(viewModel.speakerRouteEnabled ? "Speaker on" : "Speaker off")
                .accessibilityHint("Switches between the loudspeaker and the earpiece.")

                Button {
                    Task { await viewModel.toggleCallMedia() }
                } label: {
                    controlPill(icon: "video.fill", tint: .white)
                }
                .disabled(!viewModel.canChangeCallMedia)
                .accessibilityLabel("Switch to video call")
                .accessibilityHint("Starts video for this connected call.")
            }
            #endif

            if isVideoPresentation {
                Button {
                    viewModel.toggleCamera()
                } label: {
                    controlPill(icon: viewModel.cameraIcon, tint: viewModel.cameraEnabled ? .white : .orange)
                }
                .disabled(!viewModel.isJoined)
                .accessibilityLabel(viewModel.cameraEnabled ? "Turn camera off" : "Turn camera on")
                .accessibilityHint("Controls your camera. Enabled after the call connects.")

                Button {
                    viewModel.switchCamera()
                } label: {
                    controlPill(icon: "arrow.triangle.2.circlepath.camera", tint: .white)
                }
                .disabled(!viewModel.canSwitchCamera)
                .accessibilityLabel("Switch camera")
                .accessibilityHint("Uses the front or back camera when the camera is on.")

                Button {
                    Task { await viewModel.toggleCallMedia() }
                } label: {
                    controlPill(icon: "phone.fill", tint: .white)
                }
                .disabled(!viewModel.canChangeCallMedia)
                .accessibilityLabel("Switch to voice call")
                .accessibilityHint("Stops video for everyone in this connected call.")
            }

            Button(role: .destructive) {
                Task { await endAndDismissCall() }
            } label: {
                controlPill(icon: "phone.down.fill", tint: .white, background: .red)
            }
            .accessibilityLabel("End call")
            .accessibilityHint("Leaves the call and closes this screen.")
        }
        .frame(maxWidth: .infinity)
    }

    private func endAndDismissCall() async {
        await viewModel.endCall()
        ActiveCallCoordinator.shared.dismissIfMatching(callId: call.id)
    }

    @ViewBuilder
    private func callStatusChip(title: String, icon: String, tint: Color) -> some View {
        Label(title, systemImage: icon)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                Capsule(style: .continuous)
                    .fill(tint.opacity(0.16))
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(tint.opacity(0.34), lineWidth: 1)
            )
    }

    private func controlPill(icon: String, tint: Color, background: Color = Color.white.opacity(0.16)) -> some View {
        Image(systemName: icon)
            .font(.headline.weight(.bold))
            .foregroundStyle(tint)
            .frame(width: 52, height: 52)
            .background(Circle().fill(background))
            .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 1))
    }
}

private struct CallCanvasHost: UIViewRepresentable {
    let sourceView: UIView

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        if sourceView.superview !== uiView {
            sourceView.removeFromSuperview()
            sourceView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            sourceView.frame = uiView.bounds
            uiView.addSubview(sourceView)
        } else {
            sourceView.frame = uiView.bounds
        }
    }
}

@MainActor
final class ChatCallViewModel: NSObject, ObservableObject {
    @Published private(set) var isJoined = false
    @Published private(set) var micEnabled = true
    @Published private(set) var cameraEnabled = true
    @Published private(set) var isVideoMode = false
    @Published private(set) var hasResolvedMediaMode = false
    /// Loudspeaker vs earpiece (voice calls). Synced from Agora after join / toggled in-call.
    @Published private(set) var speakerRouteEnabled = false
    private var userChosenSpeakerRoute: Bool?
    @Published private(set) var isGroupCall = false
    @Published private(set) var isOutgoingCall = false
    @Published private(set) var receiverAppearsOnline = true
    @Published var errorMessage: String?
    @Published private(set) var statusText: String = "Connecting…"
    @Published private(set) var shouldDismiss = false

#if canImport(AgoraRtcKit)
    let remoteVideoView = UIView(frame: .zero)
    let localVideoView = UIView(frame: .zero)
    private var engine: AgoraRtcEngineKit?
    private var currentRemoteUid: UInt?
#else
    let remoteVideoView = UIView(frame: .zero)
    let localVideoView = UIView(frame: .zero)
#endif

    private let functions = FunctionsService.shared
    private var sessionListener: ListenerRegistration?
    private var joinedCall: ChatCallDescriptor?
    private var joinedUser: AppSessionUser?
    private var didMarkEnded = false
    private var outgoingRingTimeoutTask: Task<Void, Never>?
    private let outgoingRingTimeoutSeconds: TimeInterval = 60
    private var joiningSessionId: String?
    private var isJoining = false
    private var isKeepingDeviceAwake = false
    private var recipientPresenceListener: ListenerRegistration?
    private var recipientPresenceRecheckTask: Task<Void, Never>?
    private var receiverDeviceAcknowledgedRing = false
    private var receiverPresenceState = "offline"
    private var receiverLastActiveAt: Date?
    /// Presence heartbeats arrive every ~30 s; anything older means the recipient's app is not reachable.
    private let receiverPresenceFreshness: TimeInterval = 75

    private struct CallSessionContext {
        let chatId: String
        let callerId: String
        let receiverId: String
        let callType: String
        let isGroup: Bool
    }

    var micIcon: String { micEnabled ? "mic.fill" : "mic.slash.fill" }
    var cameraIcon: String { cameraEnabled ? "video.fill" : "video.slash.fill" }
    var shouldShowLocalPreview: Bool { isJoined && isVideoMode && cameraEnabled }
    var canSwitchCamera: Bool { isJoined && cameraEnabled }
    var isRemotelyConnected: Bool { currentRemoteUid != nil }
    var canChangeCallMedia: Bool { isJoined && isRemotelyConnected }
    private var isOutboundRinging: Bool {
        isOutgoingCall && !isGroupCall && receiverAppearsOnline
    }

    var connectionStatusTitle: String {
        if isRemotelyConnected {
            return "Connected"
        }
        if isOutgoingCall {
            return isOutboundRinging ? "Ringing" : "Calling"
        }
        return "Connecting"
    }

    var callPhaseSubtitle: String {
        if isRemotelyConnected {
            return "Your call is live."
        }
        if isGroupCall {
            return isOutgoingCall ? "Waiting for others to join." : "Joining the group call."
        }
        if isOutgoingCall {
            return isOutboundRinging
                ? "Their phone is ringing…"
                : "Reaching their phone… They'll see a missed call if they're offline."
        }
        return "Connecting to \(joinedCall?.peerName ?? "caller")…"
    }

    func join(call: ChatCallDescriptor, user: AppSessionUser) async {
        let cleanSessionId = call.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSessionId.isEmpty else {
            ChatSoundEffects.shared.stopCallRing()
            errorMessage = "Call session reference is missing. Close this screen and start the call again."
            statusText = "Couldn’t connect"
            return
        }
        if joiningSessionId == cleanSessionId && (isJoining || isJoined || sessionListener != nil) {
            return
        }
        isJoining = true
        joiningSessionId = cleanSessionId
        defer { isJoining = false }
        joinedCall = call
        joinedUser = user
        didMarkEnded = false
        userChosenSpeakerRoute = nil
        shouldDismiss = false
        isVideoMode = call.isVideo
        hasResolvedMediaMode = true
        cameraEnabled = call.isVideo
        let resolvedChannelName = {
            let cleanProvided = call.channelName.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleanProvided.isEmpty ? "call_\(cleanSessionId)" : cleanProvided
        }()

        let outgoing =
            user.uid.trimmingCharacters(in: .whitespacesAndNewlines)
            == call.callerId.trimmingCharacters(in: .whitespacesAndNewlines)
        isOutgoingCall = outgoing
        // Reaching an FCM/APNs route is not proof that the recipient is currently ringing.
        // The Firestore session listener changes this only when their device acknowledges it.
        receiverAppearsOnline = outgoing ? false : call.receiverAppearsOnline
        receiverDeviceAcknowledgedRing = false
        receiverPresenceState = "offline"
        receiverLastActiveAt = nil
        statusText = outgoing ? "Calling…" : "Connecting…"
        let sessionContext = await loadCallSessionContext(callId: cleanSessionId)
        guard isStillJoining(cleanSessionId) else { return }
        isGroupCall = sessionContext?.isGroup ?? false
        startSessionStateListener(call: call)
        if outgoing, let sessionContext, !sessionContext.isGroup {
            startRecipientPresenceListener(receiverId: sessionContext.receiverId)
        }
        if outgoing {
            refreshOutgoingRingingPresentation()
            startOutgoingRingTimeoutIfNeeded()
        } else {
            ChatSoundEffects.shared.stopCallRing()
        }
        let agoraUid = stableAgoraUid(for: user.uid)

#if canImport(AgoraRtcKit)
        do {
            let result = try await functions.call(
                function: .getAgoraRtcToken,
                data: [
                    "sessionId": cleanSessionId,
                    "channelName": resolvedChannelName,
                    "uid": Int(agoraUid),
                    "role": "publisher"
                ],
                requiresAppCheck: true
            )
            // Hanging up while the token was in flight must not join Agora behind a closed screen;
            // that leaves the shared engine in the channel and blocks the next call.
            guard isStillJoining(cleanSessionId) else { return }

            let token = parseToken(from: result) ?? ""
            let appId = resolveAgoraAppId(serverProvidedAppId: parseAppId(from: result))
            guard !appId.isEmpty else {
                throw NSError(
                    domain: "agora",
                    code: 1,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Missing Agora App ID. Set AGORA_APP_ID in VolunteersAppiOS/Config/ClientKeys.xcconfig (see ClientKeys.xcconfig.example), or deploy getAgoraRtcToken so the response includes appId."
                    ]
                )
            }
            guard !token.isEmpty else {
                throw NSError(domain: "agora", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing Agora token."])
            }

            if outgoing {
                refreshOutgoingRingingPresentation()
            } else {
                statusText = "Connecting…"
            }
            let engine = AgoraRtcEngineKit.sharedEngine(withAppId: appId, delegate: self)
            self.engine = engine

            engine.setChannelProfile(.communication)
            engine.enableAudio()
            // Keep the video subsystem available for a live voice-to-video upgrade,
            // but never start the camera unless this participant has enabled it.
            engine.enableVideo()
            engine.setDefaultAudioRouteToSpeakerphone(call.isVideo)

            if call.isVideo {
                engine.enableVideo()
                configureLocalVideo(engine: engine)
                engine.startPreview()
            }

            let joinCode = engine.joinChannel(
                byToken: token,
                channelId: resolvedChannelName,
                info: nil,
                uid: agoraUid,
                joinSuccess: nil
            )
            if joinCode != 0 {
                throw NSError(domain: "agora.join", code: Int(joinCode), userInfo: [NSLocalizedDescriptionKey: "Agora join failed with code \(joinCode)."])
            }

            if outgoing {
                refreshOutgoingRingingPresentation(forceToneRestart: true)
            }

            await markCallJoined(call: call, user: user)
            guard isStillJoining(cleanSessionId) else {
                cleanupEngine()
                return
            }
            micEnabled = true
            applySessionMediaMode(call.isVideo, localCameraEnabled: call.isVideo)
            speakerRouteEnabled = engine.isSpeakerphoneEnabled()
        } catch {
            ChatSoundEffects.shared.stopCallRing()
            guard isStillJoining(cleanSessionId) else { return }
            errorMessage = AppErrorMapper.message(from: error)
        }
#else
        _ = user
        ChatSoundEffects.shared.stopCallRing()
        errorMessage = "Agora SDK is not linked."
        statusText = "Unavailable"
#endif
    }

    private func isStillJoining(_ sessionId: String) -> Bool {
        !didMarkEnded
            && joiningSessionId == sessionId
            && joinedCall?.id.trimmingCharacters(in: .whitespacesAndNewlines) == sessionId
    }

    func leave() {
        let sessionIdForCallKit = joinedCall?.id.trimmingCharacters(in: .whitespacesAndNewlines)
        outgoingRingTimeoutTask?.cancel()
        outgoingRingTimeoutTask = nil
        sessionListener?.remove()
        sessionListener = nil
        if !didMarkEnded, let joinedCall, let joinedUser {
            didMarkEnded = true
            Task { await markCallEnded(call: joinedCall, user: joinedUser) }
        }
        cleanupEngine()
        joinedCall = nil
        joinedUser = nil
        joiningSessionId = nil
        if let sessionIdForCallKit, !sessionIdForCallKit.isEmpty {
            CallKitIncomingCallCoordinator.shared.reportCallEnded(sessionId: sessionIdForCallKit)
        }
    }

    func endCall() async {
        let sessionIdForCallKit = joinedCall?.id.trimmingCharacters(in: .whitespacesAndNewlines)
        outgoingRingTimeoutTask?.cancel()
        outgoingRingTimeoutTask = nil
        sessionListener?.remove()
        sessionListener = nil
        if !didMarkEnded, let joinedCall, let joinedUser {
            didMarkEnded = true
            // Firestore only completes once the server acks; offline that would freeze the hang-up.
            Task { await markCallEnded(call: joinedCall, user: joinedUser) }
        }
        cleanupEngine()
        joinedCall = nil
        joinedUser = nil
        joiningSessionId = nil
        if let sessionIdForCallKit, !sessionIdForCallKit.isEmpty {
            CallKitIncomingCallCoordinator.shared.reportCallEnded(sessionId: sessionIdForCallKit)
        }
    }

    private func cleanupEngine() {
        if let endedCallId = joinedCall?.id {
            ActiveCallCoordinator.shared.recordCallEnded(callId: endedCallId)
        }
        stopRecipientPresenceListener()
        ChatSoundEffects.shared.stopCallRing()
#if canImport(AgoraRtcKit)
        if let engine {
            engine.muteLocalAudioStream(true)
            engine.muteLocalVideoStream(true)
            engine.stopPreview()
            engine.leaveChannel(nil)
        }
        AgoraRtcEngineKit.destroy()
        engine = nil
        currentRemoteUid = nil
#endif
        isJoined = false
        speakerRouteEnabled = false
        statusText = "Ended"
    }

    func beginKeepingDeviceAwake() {
        guard !isKeepingDeviceAwake else { return }
        isKeepingDeviceAwake = true
        CallKeepAwake.begin()
    }

    func endKeepingDeviceAwake() {
        guard isKeepingDeviceAwake else { return }
        isKeepingDeviceAwake = false
        CallKeepAwake.end()
    }

    func toggleSpeakerRoute() {
#if canImport(AgoraRtcKit)
        guard let engine, isJoined else { return }
        speakerRouteEnabled.toggle()
        userChosenSpeakerRoute = speakerRouteEnabled
        engine.setEnableSpeakerphone(speakerRouteEnabled)
#endif
    }

    private func startSessionStateListener(call: ChatCallDescriptor) {
        let cleanCallId = call.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCallId.isEmpty else { return }

        sessionListener?.remove()
        sessionListener = Firestore.firestore()
            .collection(FirestoreCollection.callSessions.rawValue)
            .document(cleanCallId)
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let self else { return }
                let data = snapshot?.data()
                let status = (data?["status"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased() ?? ""
                let callType = (data?["callType"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased() ?? ""
                let ringingParticipantIds = (data?["ringingParticipantIds"] as? [String] ?? [])
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                let participantIds = (data?["participantIds"] as? [String] ?? [])
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                let isGroup = (data?["isGroup"] as? Bool ?? false) || participantIds.count > 2

                Task { @MainActor in
                    if callType == "audio" || callType == "video" {
                        self.applySessionMediaMode(callType == "video")
                    }
                    if self.isOutgoingCall, !isGroup,
                       let localUid = self.joinedUser?.uid.trimmingCharacters(in: .whitespacesAndNewlines),
                       !localUid.isEmpty {
                        self.isGroupCall = false
                        self.receiverDeviceAcknowledgedRing = ringingParticipantIds.contains { $0 != localUid }
                        self.updateReceiverReachability()
                    }
                    guard ["ended", "declined", "missed"].contains(status) else { return }
                    guard !self.didMarkEnded else { return }
                    self.didMarkEnded = true
                    self.cleanupEngine()
                    CallKitIncomingCallCoordinator.shared.reportCallEnded(sessionId: cleanCallId)
                    self.shouldDismiss = true
                }
            }
    }

    /// "Ringing" when the recipient's device acknowledged the invite or their app is online;
    /// "Calling" otherwise. The caller hears a tone in both states until someone answers or hangs up.
    private func refreshOutgoingRingingPresentation(forceToneRestart: Bool = false) {
        guard isOutgoingCall, currentRemoteUid == nil, joinedCall != nil else { return }
        if isGroupCall {
            ChatSoundEffects.shared.playOutgoingWaitingTone(recipientReachable: true, forceRestart: forceToneRestart)
            return
        }
        statusText = receiverAppearsOnline ? "Ringing…" : "Calling…"
        ChatSoundEffects.shared.playOutgoingWaitingTone(
            recipientReachable: receiverAppearsOnline,
            forceRestart: forceToneRestart
        )
    }

    private func updateReceiverReachability() {
        let presenceIsFresh = receiverLastActiveAt.map {
            Date().timeIntervalSince($0) <= receiverPresenceFreshness
        } ?? false
        let reachable = receiverDeviceAcknowledgedRing
            || (receiverPresenceState == "online" && presenceIsFresh)
        if reachable != receiverAppearsOnline {
            receiverAppearsOnline = reachable
        }
        refreshOutgoingRingingPresentation()
    }

    private func startRecipientPresenceListener(receiverId: String) {
        let cleanReceiverId = receiverId.trimmingCharacters(in: .whitespacesAndNewlines)
        stopRecipientPresenceListener()
        guard !cleanReceiverId.isEmpty else { return }
        recipientPresenceListener = Firestore.firestore()
            .collection(FirestoreCollection.users.rawValue)
            .document(cleanReceiverId)
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let self, let data = snapshot?.data() else { return }
                let state = (data["presenceState"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased() ?? "offline"
                let lastActiveAt = (data["lastActiveAt"] as? Timestamp)?.dateValue()
                Task { @MainActor in
                    self.receiverPresenceState = state
                    self.receiverLastActiveAt = lastActiveAt
                    self.updateReceiverReachability()
                }
            }
        // Heartbeats stop silently when the recipient's app is killed, so re-check freshness.
        recipientPresenceRecheckTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard !Task.isCancelled, let self else { return }
                guard !self.isRemotelyConnected else { return }
                self.updateReceiverReachability()
            }
        }
    }

    private func stopRecipientPresenceListener() {
        recipientPresenceListener?.remove()
        recipientPresenceListener = nil
        recipientPresenceRecheckTask?.cancel()
        recipientPresenceRecheckTask = nil
    }

    private func markCallJoined(call: ChatCallDescriptor, user: AppSessionUser) async {
        let cleanCallId = call.id.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUid = user.uid.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCallerId = call.callerId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCallId.isEmpty, !cleanUid.isEmpty else { return }
        let context = await loadCallSessionContext(callId: cleanCallId)

        var update: [String: Any] = [
            "acceptedParticipantIds": FieldValue.arrayUnion([cleanUid]),
            "updatedAt": FieldValue.serverTimestamp()
        ]

        if let context, !context.isGroup, !cleanCallerId.isEmpty, cleanUid != cleanCallerId {
            update["status"] = "accepted"
        }

        try? await Firestore.firestore()
            .collection(FirestoreCollection.callSessions.rawValue)
            .document(cleanCallId)
            .updateData(update)
    }

    private func markCallEnded(call: ChatCallDescriptor, user: AppSessionUser) async {
        let cleanCallId = call.id.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUid = user.uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCallId.isEmpty, !cleanUid.isEmpty else { return }
        let context = await loadCallSessionContext(callId: cleanCallId)
        let shouldEndWholeCall: Bool = {
            guard let context else { return true }
            if !context.isGroup { return true }
            return cleanUid == context.callerId
        }()

        // Server history only finalizes `ended`/`declined` (an unanswered `ended` becomes a missed call);
        // a client-written `missed` left the chat preview and call log stuck on "ringing".
        await CallSessionWriter.end(callId: cleanCallId, uid: cleanUid, endWholeCall: shouldEndWholeCall)
    }

    private func markCallMissed(call: ChatCallDescriptor, user: AppSessionUser) async {
        let cleanCallId = call.id.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUid = user.uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCallId.isEmpty, !cleanUid.isEmpty else { return }
        let context = await loadCallSessionContext(callId: cleanCallId)
        guard context?.isGroup != true else { return }

        let ref = Firestore.firestore()
            .collection(FirestoreCollection.callSessions.rawValue)
            .document(cleanCallId)
        let snap = try? await ref.getDocument()
        let currentStatus = ((snap?.data()?["status"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard currentStatus == "ringing" else { return }

        await CallSessionWriter.end(callId: cleanCallId, uid: cleanUid, endWholeCall: true)
    }

    private func startOutgoingRingTimeoutIfNeeded() {
        outgoingRingTimeoutTask?.cancel()
        guard isOutgoingCall, !isGroupCall else { return }
        outgoingRingTimeoutTask = Task { [weak self] in
            guard let self else { return }
            let nanos = UInt64(self.outgoingRingTimeoutSeconds * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard !self.didMarkEnded,
                      self.isOutgoingCall,
                      self.currentRemoteUid == nil,
                      let call = self.joinedCall,
                      let user = self.joinedUser else {
                    return
                }
                self.didMarkEnded = true
                let sessionId = call.id.trimmingCharacters(in: .whitespacesAndNewlines)
                Task {
                    await self.markCallMissed(call: call, user: user)
                    await MainActor.run {
                        self.cleanupEngine()
                        if !sessionId.isEmpty {
                            CallKitIncomingCallCoordinator.shared.reportCallEnded(sessionId: sessionId)
                        }
                        self.shouldDismiss = true
                    }
                }
            }
        }
    }

    func toggleMic() {
#if canImport(AgoraRtcKit)
        guard let engine else { return }
        micEnabled.toggle()
        engine.muteLocalAudioStream(!micEnabled)
#endif
    }

    func toggleCamera() {
#if canImport(AgoraRtcKit)
        guard let engine, isJoined, isVideoMode else { return }
        cameraEnabled.toggle()
        engine.muteLocalVideoStream(!cameraEnabled)
        if cameraEnabled {
            engine.startPreview()
        } else {
            engine.stopPreview()
        }
#endif
    }

    func switchCamera() {
#if canImport(AgoraRtcKit)
        engine?.switchCamera()
#endif
    }

    func toggleCallMedia() async {
#if canImport(AgoraRtcKit)
        guard isJoined, isRemotelyConnected, let call = joinedCall else { return }
        let nextIsVideo = !isVideoMode
        do {
            try await Firestore.firestore()
                .collection(FirestoreCollection.callSessions.rawValue)
                .document(call.id)
                .updateData([
                    "callType": nextIsVideo ? "video" : "audio",
                    "updatedAt": FieldValue.serverTimestamp(),
                ])
            applySessionMediaMode(nextIsVideo, localCameraEnabled: nextIsVideo)
        } catch {
            errorMessage = "Couldn’t switch call media. Keep the call connected and try again."
        }
#endif
    }

    private func applySessionMediaMode(_ isVideo: Bool, localCameraEnabled: Bool? = nil) {
        // Runs on every session snapshot; only a real audio/video switch may override the user's route.
        if !hasResolvedMediaMode || isVideoMode != isVideo {
            userChosenSpeakerRoute = nil
        }
        hasResolvedMediaMode = true
        isVideoMode = isVideo
        if let localCameraEnabled {
            cameraEnabled = localCameraEnabled
        } else if !isVideo {
            cameraEnabled = false
        }

#if canImport(AgoraRtcKit)
        guard let engine else { return }
        engine.enableVideo()
        if isVideo {
            if cameraEnabled {
                configureLocalVideo(engine: engine)
                engine.muteLocalVideoStream(false)
                engine.startPreview()
            }
        } else {
            engine.muteLocalVideoStream(true)
            engine.stopPreview()
        }
        engine.setEnableSpeakerphone(userChosenSpeakerRoute ?? isVideo)
        speakerRouteEnabled = engine.isSpeakerphoneEnabled()
#endif
    }

#if canImport(AgoraRtcKit)
    private func configureLocalVideo(engine: AgoraRtcEngineKit) {
        let canvas = AgoraRtcVideoCanvas()
        canvas.uid = 0
        canvas.view = localVideoView
        canvas.renderMode = .hidden
        engine.setupLocalVideo(canvas)
    }

    private func configureRemoteVideo(engine: AgoraRtcEngineKit, uid: UInt) {
        let canvas = AgoraRtcVideoCanvas()
        canvas.uid = uid
        canvas.view = remoteVideoView
        canvas.renderMode = .hidden
        engine.setupRemoteVideo(canvas)
    }

    private func resolveAgoraAppId(serverProvidedAppId: String?) -> String {
        let fromClient = ClientRuntimeConfig.agoraAppId
        if !fromClient.isEmpty {
            return fromClient
        }
        if let envAppId = ProcessInfo.processInfo.environment["AGORA_APP_ID"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !envAppId.isEmpty {
            return envAppId
        }
        if let serverProvidedAppId, !serverProvidedAppId.isEmpty {
            return serverProvidedAppId
        }
        return ""
    }
#endif

    private func parseToken(from result: Any?) -> String? {
        if let token = (result as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            return token
        }
        guard let map = result as? [String: Any] else { return nil }
        for key in ["token", "rtcToken", "agoraRtcToken", "agora_token"] {
            if let token = (map[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !token.isEmpty {
                return token
            }
        }
        if let nested = map["data"] as? [String: Any], let token = parseToken(from: nested) { return token }
        if let nested = map["result"] as? [String: Any], let token = parseToken(from: nested) { return token }
        return nil
    }

    private func parseAppId(from result: Any?) -> String? {
        guard let map = result as? [String: Any] else { return nil }
        for key in ["appId", "agoraAppId", "agora_app_id", "app_id"] {
            if let appId = (map[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !appId.isEmpty {
                return appId
            }
        }
        if let nested = map["data"] as? [String: Any], let appId = parseAppId(from: nested) { return appId }
        if let nested = map["result"] as? [String: Any], let appId = parseAppId(from: nested) { return appId }
        return nil
    }

    private func stableAgoraUid(for firebaseUid: String) -> UInt {
        let cleanUid = firebaseUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let hash = javaStringHashCode(cleanUid)
        if hash == Int32.min {
            return 1
        }
        let positive = abs(Int(hash))
        return UInt(max(positive, 1))
    }

    private func javaStringHashCode(_ text: String) -> Int32 {
        var hash: Int32 = 0
        for codeUnit in text.utf16 {
            hash = hash &* 31 &+ Int32(codeUnit)
        }
        return hash
    }

    private func loadCallSessionContext(callId: String) async -> CallSessionContext? {
        let cleanCallId = callId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCallId.isEmpty else { return nil }
        guard let snapshot = try? await Firestore.firestore()
            .collection(FirestoreCollection.callSessions.rawValue)
            .document(cleanCallId)
            .getDocument(),
              let data = snapshot.data() else {
            return nil
        }

        let chatId = ((data["chatId"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let callerId = ((data["callerId"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let receiverId = ((data["receiverId"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let callType = ((data["callType"] as? String) ?? "audio").trimmingCharacters(in: .whitespacesAndNewlines)
        let participantIds = (data["participantIds"] as? [String] ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let isGroupFlag = data["isGroup"] as? Bool ?? false
        let isGroup = isGroupFlag || participantIds.count > 2
        guard !chatId.isEmpty else { return nil }

        return CallSessionContext(
            chatId: chatId,
            callerId: callerId,
            receiverId: receiverId,
            callType: callType.isEmpty ? "audio" : callType,
            isGroup: isGroup
        )
    }

}

#if canImport(AgoraRtcKit)
extension ChatCallViewModel: AgoraRtcEngineDelegate {
    nonisolated func rtcEngine(_ engine: AgoraRtcEngineKit, didJoinChannel channel: String, withUid uid: UInt, elapsed: Int) {
        Task { @MainActor in
            self.isJoined = true
            self.speakerRouteEnabled = engine.isSpeakerphoneEnabled()
            if self.isGroupCall {
                self.statusText = self.isOutgoingCall ? "Waiting for others…" : "Joined group call"
            } else {
                self.statusText = self.isOutgoingCall
                    ? (self.receiverAppearsOnline ? "Ringing…" : "Calling…")
                    : "Connecting…"
            }
            if self.isOutgoingCall, self.currentRemoteUid == nil {
                // Agora reconfigures the audio session on join; reattach the waiting tone.
                self.refreshOutgoingRingingPresentation(forceToneRestart: true)
            } else {
                ChatSoundEffects.shared.stopCallRing()
            }
        }
    }

    nonisolated func rtcEngine(_ engine: AgoraRtcEngineKit, didJoinedOfUid uid: UInt, elapsed: Int) {
        Task { @MainActor in
            ChatSoundEffects.shared.stopCallRing()
            self.stopRecipientPresenceListener()
            self.outgoingRingTimeoutTask?.cancel()
            self.outgoingRingTimeoutTask = nil
            self.currentRemoteUid = uid
            self.configureRemoteVideo(engine: engine, uid: uid)
            // The waiting tone's session forces the loudspeaker; restore the call's own route.
            engine.setEnableSpeakerphone(self.userChosenSpeakerRoute ?? self.isVideoMode)
            self.speakerRouteEnabled = engine.isSpeakerphoneEnabled()
            self.statusText = "Connected"
        }
    }

    nonisolated func rtcEngine(_ engine: AgoraRtcEngineKit, didOfflineOfUid uid: UInt, reason: AgoraUserOfflineReason) {
        Task { @MainActor in
            self.currentRemoteUid = nil
            self.statusText = "Peer left"
        }
    }

    nonisolated func rtcEngine(_ engine: AgoraRtcEngineKit, didOccurError errorCode: AgoraErrorCode) {
        Task { @MainActor in
            self.errorMessage = "Agora error: \(errorCode.rawValue)"
        }
    }
}
#endif
