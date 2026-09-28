import SwiftUI

struct AuthBrandHeader: View {
    var logoSize: CGFloat = 68
    var titleColor: Color = .primary

    var body: some View {
        VStack(spacing: 8) {
            BrandSymbolView(
                assetName: BrandAsset.appLogo,
                fallbackSystemName: "person.3.sequence.fill",
                size: logoSize,
                useTemplate: false
            )
            Text("Volunteers App")
                .font(.title3.weight(.semibold))
                .foregroundStyle(titleColor)
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
    }
}

struct AuthHeroCard<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.07, green: 0.13, blue: 0.20),
                    Color(red: 0.13, green: 0.22, blue: 0.33)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [
                    Color.white.opacity(0.12),
                    Color.clear
                ],
                center: .topTrailing,
                startRadius: 8,
                endRadius: 220
            )

            content
                .padding(20)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

struct AuthInfoCard<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.93, green: 0.96, blue: 0.99),
                                Color.white
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color(red: 0.28, green: 0.42, blue: 0.58).opacity(0.18), lineWidth: 1)
            )
    }
}
