import SwiftUI
import UIKit

enum BrandAsset {
    static let appLogo = "brand_app_logo"
    static let companyMark = "brand_company_mark"
    static let avatarPlaceholder = "brand_avatar_placeholder"

    static let tabEvents = "tab_events"
    static let tabJobs = "tab_jobs"
    static let tabActivity = "tab_activity"
    static let tabWallet = "tab_wallet"
    static let tabCommunity = "tab_community"
    static let tabTools = "tab_tools"
    static let tabProfile = "tab_profile"
    static let tabHosted = "tab_hosted"
    static let tabApplications = "tab_applications"
    static let tabPostedJobs = "tab_posted_jobs"
    static let tabDashboard = "tab_dashboard"
    static let tabControls = "tab_controls"
    static let tabSupport = "tab_support"

    static let hubMindLoom = "hub_mindloom"
    static let hubGallery = "hub_gallery"
    static let hubMarketplace = "hub_marketplace"
    static let hubSponsored = "hub_sponsored"
}

enum BrandAssetCatalog {
    static func hasImage(named name: String) -> Bool {
        UIImage(named: name) != nil
    }
}

struct BrandSymbolView: View {
    let assetName: String
    let fallbackSystemName: String
    var size: CGFloat = 20
    var useTemplate: Bool = true
    var tint: Color = .primary

    var body: some View {
        if assetName == BrandAsset.appLogo {
            VolunteersAppLogoVectorView()
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            resolvedImage
                .renderingMode(useTemplate ? .template : .original)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
        }
    }

    private var resolvedImage: Image {
        if BrandAssetCatalog.hasImage(named: assetName) {
            return Image(assetName)
        }
        return Image(systemName: fallbackSystemName)
    }
}

private struct VolunteersAppLogoVectorView: View {
    private var heartFill: Color {
        Color(red: 98 / 255, green: 0 / 255, blue: 238 / 255)
    }

    private var loopStroke: Color {
        Color(red: 55 / 255, green: 0 / 255, blue: 179 / 255)
    }

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let scale = side / 108
            let transform = CGAffineTransform(scaleX: scale, y: scale)

            ZStack {
                Circle()
                    .fill(Color.white)
                    .frame(width: 80 * scale, height: 80 * scale)

                heartPath
                    .applying(transform)
                    .fill(heartFill)

                loopPath
                    .applying(transform)
                    .stroke(loopStroke, style: StrokeStyle(lineWidth: 2 * scale, lineCap: .round, lineJoin: .round))
            }
            .frame(width: side, height: side)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private var heartPath: Path {
        var path = Path()
        path.move(to: CGPoint(x: 54, y: 74.5))
        path.addLine(to: CGPoint(x: 51.9, y: 72.6))
        path.addCurve(
            to: CGPoint(x: 39.5, y: 56),
            control1: CGPoint(x: 44.4, y: 65.8),
            control2: CGPoint(x: 39.5, y: 61.4)
        )
        path.addCurve(
            to: CGPoint(x: 47.3, y: 48.2),
            control1: CGPoint(x: 39.5, y: 51.6),
            control2: CGPoint(x: 42.9, y: 48.2)
        )
        path.addCurve(
            to: CGPoint(x: 54, y: 51.2),
            control1: CGPoint(x: 49.8, y: 48.2),
            control2: CGPoint(x: 52.2, y: 49.4)
        )
        path.addCurve(
            to: CGPoint(x: 60.7, y: 48.2),
            control1: CGPoint(x: 55.8, y: 49.4),
            control2: CGPoint(x: 58.2, y: 48.2)
        )
        path.addCurve(
            to: CGPoint(x: 68.5, y: 56),
            control1: CGPoint(x: 65.1, y: 48.2),
            control2: CGPoint(x: 68.5, y: 51.6)
        )
        path.addCurve(
            to: CGPoint(x: 56.1, y: 72.6),
            control1: CGPoint(x: 68.5, y: 61.4),
            control2: CGPoint(x: 63.6, y: 65.8)
        )
        path.addLine(to: CGPoint(x: 54, y: 74.5))
        path.closeSubpath()
        return path
    }

    private var loopPath: Path {
        var path = Path()
        path.move(to: CGPoint(x: 40, y: 54))
        path.addCurve(
            to: CGPoint(x: 54, y: 54),
            control1: CGPoint(x: 40, y: 46),
            control2: CGPoint(x: 54, y: 62)
        )
        path.addCurve(
            to: CGPoint(x: 68, y: 54),
            control1: CGPoint(x: 54, y: 46),
            control2: CGPoint(x: 68, y: 46)
        )
        path.addCurve(
            to: CGPoint(x: 54, y: 54),
            control1: CGPoint(x: 68, y: 62),
            control2: CGPoint(x: 54, y: 62)
        )
        path.addCurve(
            to: CGPoint(x: 40, y: 54),
            control1: CGPoint(x: 54, y: 46),
            control2: CGPoint(x: 40, y: 46)
        )
        return path
    }
}

struct BrandTabLabel: View {
    let title: String
    let assetName: String
    let fallbackSystemName: String

    var body: some View {
        VStack(spacing: 2) {
            BrandSymbolView(
                assetName: assetName,
                fallbackSystemName: fallbackSystemName,
                size: 18
            )
            Text(title)
        }
    }
}
