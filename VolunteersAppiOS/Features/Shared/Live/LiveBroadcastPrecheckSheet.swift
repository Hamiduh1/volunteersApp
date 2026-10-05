import AVFoundation
import SwiftUI
import UIKit

struct LiveBroadcastPrecheckSheet: View {
    let onCancel: () -> Void
    let onReady: () -> Void

    @StateObject private var viewModel = LiveBroadcastPrecheckViewModel()
    @Environment(\.openURL) private var openURL
    @State private var didConfirmGoLive = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    heroCard

                    if viewModel.showCameraPreview {
                        LiveCameraPreviewCard()
                            .frame(height: 220)
                    }

                    VStack(spacing: 10) {
                        ForEach(viewModel.results) { result in
                            checkRow(result)
                        }
                    }

                    if viewModel.results.contains(where: {
                        if case .needsSettings = $0.state { return true }
                        return false
                    }) {
                        LiveModernSecondaryButton(
                            title: "Open Settings",
                            systemImage: "gearshape.fill"
                        ) {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                openURL(url)
                            }
                        }
                    }

                    LiveModernSecondaryButton(
                        title: viewModel.isRunning ? "Checking..." : "Run Checks Again",
                        systemImage: "arrow.clockwise",
                        isLoading: viewModel.isRunning,
                        isDisabled: viewModel.isRunning
                    ) {
                        Task { await viewModel.runChecks() }
                    }

                    LiveModernPrimaryButton(
                        title: "Go Live",
                        systemImage: "video.fill",
                        tint: LivePalette.accent,
                        isDisabled: !viewModel.canProceed || viewModel.isRunning || didConfirmGoLive
                    ) {
                        // onReady can fire twice while the sheet animates away.
                        guard !didConfirmGoLive else { return }
                        didConfirmGoLive = true
                        onReady()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("Broadcast Check")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel", action: onCancel)
                }
            }
            .task {
                await viewModel.runChecks()
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private var heroCard: some View {
        LiveModernCard {
            VStack(alignment: .leading, spacing: 8) {
                Label("Ready your studio", systemImage: "checkmark.shield.fill")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.primary)

                Text("We verify camera, microphone, and internet before you start broadcasting so viewers get a stable stream.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func checkRow(_ result: LiveBroadcastCheckResult) -> some View {
        LiveModernCard {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: result.id.systemImage)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(iconTint(for: result.state))
                    .frame(width: 34, height: 34)
                    .background(
                        Circle().fill(iconTint(for: result.state).opacity(0.14))
                    )

                VStack(alignment: .leading, spacing: 4) {
                    Text(result.title)
                        .font(.subheadline.weight(.semibold))
                    Text(result.state.detailText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                Image(systemName: statusIcon(for: result.state))
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(iconTint(for: result.state))
            }
        }
    }

    private func statusIcon(for state: LiveBroadcastCheckState) -> String {
        switch state {
        case .pending:
            return "circle"
        case .running:
            return "arrow.triangle.2.circlepath"
        case .passed:
            return "checkmark.circle.fill"
        case .failed:
            return "xmark.circle.fill"
        case .needsSettings:
            return "gearshape.circle.fill"
        }
    }

    private func iconTint(for state: LiveBroadcastCheckState) -> Color {
        switch state {
        case .pending, .running:
            return .secondary
        case .passed:
            return .green
        case .failed:
            return .red
        case .needsSettings:
            return .orange
        }
    }
}

private struct LiveCameraPreviewCard: View {
    var body: some View {
        LiveModernCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("Camera preview")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                LiveCameraPreviewRepresentable()
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }
}

private struct LiveCameraPreviewRepresentable: UIViewRepresentable {
    func makeUIView(context: Context) -> LiveCameraPreviewView {
        let view = LiveCameraPreviewView()
        view.startIfAuthorized()
        return view
    }

    func updateUIView(_ uiView: LiveCameraPreviewView, context: Context) {
        uiView.startIfAuthorized()
    }

    static func dismantleUIView(_ uiView: LiveCameraPreviewView, coordinator: ()) {
        uiView.stop()
    }
}

private final class LiveCameraPreviewView: UIView {
    private let previewLayer = AVCaptureVideoPreviewLayer()
    private var captureSession: AVCaptureSession?
    private var isConfigured = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        previewLayer.videoGravity = .resizeAspectFill
        layer.addSublayer(previewLayer)
        backgroundColor = .black
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer.frame = bounds
    }

    func startIfAuthorized() {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { return }
        guard !isConfigured else {
            if captureSession?.isRunning == false {
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    self?.captureSession?.startRunning()
                }
            }
            return
        }

        let session = AVCaptureSession()
        session.sessionPreset = .medium

        guard
            let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
            let input = try? AVCaptureDeviceInput(device: device),
            session.canAddInput(input)
        else {
            return
        }

        session.addInput(input)
        previewLayer.session = session
        captureSession = session
        isConfigured = true

        DispatchQueue.global(qos: .userInitiated).async {
            session.startRunning()
        }
    }

    func stop() {
        captureSession?.stopRunning()
        captureSession = nil
        isConfigured = false
    }
}
