import SwiftUI
import UIKit

enum ChatPalette {
    static let brand = Color(red: 0.0, green: 0.46, blue: 0.96)
    static let brandDeep = Color(red: 0.03, green: 0.30, blue: 0.78)

    static let outgoingBubble = dynamic(
        light: UIColor(red: 0.83, green: 0.91, blue: 1.0, alpha: 1),
        dark: UIColor(red: 0.06, green: 0.27, blue: 0.56, alpha: 1)
    )
    static let incomingBubble = dynamic(
        light: .white,
        dark: UIColor(red: 0.13, green: 0.15, blue: 0.19, alpha: 1)
    )
    static let bubbleText = dynamic(
        light: UIColor(red: 0.06, green: 0.08, blue: 0.12, alpha: 1),
        dark: UIColor(white: 0.96, alpha: 1)
    )
    static let outgoingMeta = dynamic(
        light: UIColor(red: 0.33, green: 0.42, blue: 0.55, alpha: 1),
        dark: UIColor(red: 0.72, green: 0.80, blue: 0.92, alpha: 1)
    )
    static let incomingMeta = dynamic(
        light: UIColor(white: 0.45, alpha: 1),
        dark: UIColor(white: 0.62, alpha: 1)
    )
    static let readTick = dynamic(
        light: UIColor(red: 0.0, green: 0.48, blue: 1.0, alpha: 1),
        dark: UIColor(red: 0.45, green: 0.80, blue: 1.0, alpha: 1)
    )
    static let quoteOutgoing = dynamic(
        light: UIColor(red: 0.0, green: 0.30, blue: 0.75, alpha: 0.09),
        dark: UIColor(white: 1, alpha: 0.10)
    )
    static let quoteIncoming = dynamic(
        light: UIColor(white: 0, alpha: 0.05),
        dark: UIColor(white: 1, alpha: 0.07)
    )
    static let wallpaper = dynamic(
        light: UIColor(red: 0.91, green: 0.94, blue: 0.98, alpha: 1),
        dark: UIColor(red: 0.04, green: 0.06, blue: 0.10, alpha: 1)
    )
    static let doodle = dynamic(
        light: UIColor(red: 0.0, green: 0.35, blue: 0.85, alpha: 0.07),
        dark: UIColor(white: 1, alpha: 0.045)
    )
    static let systemChip = dynamic(
        light: UIColor(white: 1, alpha: 0.94),
        dark: UIColor(red: 0.12, green: 0.15, blue: 0.20, alpha: 0.96)
    )
    static let composerField = dynamic(
        light: .white,
        dark: UIColor(red: 0.14, green: 0.16, blue: 0.20, alpha: 1)
    )
    static let voiceAccentOutgoing = dynamic(
        light: UIColor(red: 0.0, green: 0.46, blue: 0.96, alpha: 1),
        dark: .white
    )

    static let senderNameColors: [Color] = [
        brand,
        Color(red: 0.42, green: 0.30, blue: 0.86),
        Color(red: 0.84, green: 0.27, blue: 0.52),
        Color(red: 0.90, green: 0.47, blue: 0.10),
        Color(red: 0.10, green: 0.60, blue: 0.80),
        Color(red: 0.62, green: 0.32, blue: 0.75)
    ]

    static func senderNameColor(for senderId: String?) -> Color {
        let key = senderId ?? ""
        let hash = key.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value }
        return senderNameColors[Int(hash % UInt32(senderNameColors.count))]
    }

    private static func dynamic(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }
}

enum ChatDateLabel {
    static func dayLabel(for date: Date, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        let startOfToday = calendar.startOfDay(for: Date())
        if let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: startOfToday).day,
           days < 7 {
            return date.formatted(.dateTime.weekday(.wide))
        }
        if calendar.isDate(date, equalTo: Date(), toGranularity: .year) {
            return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    static func listTimestamp(for date: Date, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        let startOfToday = calendar.startOfDay(for: Date())
        if let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: startOfToday).day,
           days < 7 {
            return date.formatted(.dateTime.weekday(.wide))
        }
        return date.formatted(.dateTime.day().month(.twoDigits).year(.twoDigits))
    }
}

enum ChatTickState: Equatable {
    case sent
    case delivered
    case read

    var accessibilityLabel: String {
        switch self {
        case .sent: return "Sent"
        case .delivered: return "Delivered"
        case .read: return "Read"
        }
    }
}

struct ChatCheckmarksShape: Shape {
    var isDouble: Bool

    func path(in rect: CGRect) -> Path {
        let unit = isDouble ? rect.width / 1.42 : rect.width
        let h = rect.height
        var path = Path()

        func check(offsetX: CGFloat, includeShortArm: Bool) {
            let start = CGPoint(x: rect.minX + offsetX, y: rect.minY + h * 0.56)
            let elbow = CGPoint(x: rect.minX + offsetX + unit * 0.34, y: rect.minY + h * 0.90)
            let end = CGPoint(x: rect.minX + offsetX + unit, y: rect.minY + h * 0.10)
            if includeShortArm {
                path.move(to: start)
                path.addLine(to: elbow)
            } else {
                path.move(to: CGPoint(x: elbow.x - unit * 0.12, y: elbow.y - h * 0.13))
                path.addLine(to: elbow)
            }
            path.addLine(to: end)
        }

        check(offsetX: 0, includeShortArm: true)
        if isDouble {
            check(offsetX: unit * 0.42, includeShortArm: false)
        }
        return path
    }
}

struct ChatTicksView: View {
    let state: ChatTickState
    var tint: Color
    var readTint: Color = ChatPalette.readTick
    var height: CGFloat = 10

    var body: some View {
        let isDouble = state != .sent
        ChatCheckmarksShape(isDouble: isDouble)
            .stroke(
                state == .read ? readTint : tint,
                style: StrokeStyle(lineWidth: max(1.3, height * 0.15), lineCap: .round, lineJoin: .round)
            )
            .frame(width: height * (isDouble ? 1.55 : 1.1), height: height)
            .animation(.easeInOut(duration: 0.25), value: state)
            .accessibilityElement()
            .accessibilityLabel(state.accessibilityLabel)
    }
}

/// Rounded bubble with an optional WhatsApp-style tail on the top corner. The tail is drawn
/// outside the frame so tailed and untailed bubbles in a run stay aligned.
struct ChatBubbleShape: Shape {
    var isMine: Bool
    var showsTail: Bool
    var cornerRadius: CGFloat = 14
    var tailWidth: CGFloat = 7

    func path(in rect: CGRect) -> Path {
        let radius = min(cornerRadius, rect.height / 2, rect.width / 2)
        guard showsTail else {
            return Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
        }

        let tailDrop = min(13, max(radius, rect.height - radius))
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + radius, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX + tailWidth - 2, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX + tailWidth - 2.4, y: rect.minY + 2.6),
            control: CGPoint(x: rect.maxX + tailWidth + 0.2, y: rect.minY)
        )
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + tailDrop),
            control: CGPoint(x: rect.maxX + 0.5, y: rect.minY + tailDrop * 0.45)
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
        path.addArc(
            center: CGPoint(x: rect.maxX - radius, y: rect.maxY - radius),
            radius: radius,
            startAngle: .degrees(0),
            endAngle: .degrees(90),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
        path.addArc(
            center: CGPoint(x: rect.minX + radius, y: rect.maxY - radius),
            radius: radius,
            startAngle: .degrees(90),
            endAngle: .degrees(180),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addArc(
            center: CGPoint(x: rect.minX + radius, y: rect.minY + radius),
            radius: radius,
            startAngle: .degrees(180),
            endAngle: .degrees(270),
            clockwise: false
        )
        path.closeSubpath()

        if isMine { return path }
        let mirror = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: rect.midX * 2, ty: 0)
        return path.applying(mirror)
    }
}

struct ChatOnlineDot: View {
    var size: CGFloat = 12
    var ringColor: Color = Color(.systemBackground)

    var body: some View {
        Circle()
            .fill(ChatPalette.brand)
            .frame(width: size, height: size)
            .overlay(Circle().stroke(ringColor, lineWidth: max(2, size * 0.18)))
            .accessibilityLabel("Online")
    }
}

struct ChatAvatarView: View {
    let name: String
    let urlString: String?
    var isGroup: Bool = false
    var size: CGFloat = 36
    var isOnline: Bool = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let urlString, !urlString.isEmpty, let url = URL(string: urlString) {
                    AsyncImage(url: url) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFill()
                        } else {
                            fallback
                        }
                    }
                } else {
                    fallback
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())

            if isOnline {
                ChatOnlineDot(size: max(9, size * 0.28))
                    .offset(x: 1, y: 1)
            }
        }
        .accessibilityHidden(true)
    }

    private var fallback: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [ChatPalette.brand.opacity(0.85), ChatPalette.brandDeep],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            if initials.isEmpty {
                Image(systemName: isGroup ? "person.3.fill" : "person.fill")
                    .font(.system(size: size * 0.40, weight: .semibold))
                    .foregroundStyle(.white)
            } else {
                Text(initials)
                    .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
    }

    private var initials: String {
        let words = name.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isWhitespace)
        return String(words.prefix(2).compactMap(\.first)).uppercased()
    }
}

struct ChatVoiceWaveform: View {
    let seed: String
    let progress: Double
    let activeColor: Color
    let inactiveColor: Color
    var barCount: Int = 30

    var body: some View {
        GeometryReader { proxy in
            let spacing: CGFloat = 2
            let barWidth = max(1.5, (proxy.size.width - spacing * CGFloat(barCount - 1)) / CGFloat(barCount))
            HStack(alignment: .center, spacing: spacing) {
                ForEach(Array(levels.enumerated()), id: \.offset) { index, level in
                    Capsule()
                        .fill(Double(index) / Double(barCount) < progress ? activeColor : inactiveColor)
                        .frame(width: barWidth, height: max(3, proxy.size.height * level))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
        }
        .accessibilityHidden(true)
    }

    private var levels: [CGFloat] {
        var state = seed.unicodeScalars.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1.value)) &* 1099511628211 }
        return (0..<barCount).map { index in
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let random = CGFloat((state >> 33) % 1000) / 1000
            let envelope = 0.55 + 0.45 * sin(CGFloat(index) / CGFloat(barCount) * .pi)
            return max(0.18, min(1, (0.25 + random * 0.75) * envelope))
        }
    }
}

/// Lets a message row be dragged to the right to start a reply, like WhatsApp.
struct ChatSwipeToReplyContainer<Content: View>: View {
    let isEnabled: Bool
    let onReply: () -> Void
    @ViewBuilder let content: Content

    @State private var offset: CGFloat = 0
    @State private var isArmed = false
    private let threshold: CGFloat = 58

    var body: some View {
        content
            .offset(x: offset)
            .background(alignment: .leading) {
                Image(systemName: "arrowshape.turn.up.left.fill")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(ChatPalette.brand)
                    .frame(width: 30, height: 30)
                    .background(ChatPalette.systemChip, in: Circle())
                    .shadow(color: .black.opacity(0.10), radius: 3, x: 0, y: 1)
                    .scaleEffect(isArmed ? 1.08 : 0.6 + 0.4 * progress)
                    .opacity(progress)
                    .padding(.leading, 4)
                    .accessibilityHidden(true)
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 18)
                    .onChanged { value in
                        let dx = value.translation.width
                        let dy = value.translation.height
                        guard offset > 0 || (dx > 0 && abs(dx) > abs(dy) * 1.6) else { return }
                        let clamped = max(0, dx)
                        offset = clamped < threshold ? clamped : threshold + (clamped - threshold) * 0.25
                        isArmed = clamped >= threshold
                    }
                    .onEnded { _ in
                        if isArmed { onReply() }
                        isArmed = false
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                            offset = 0
                        }
                    },
                including: isEnabled ? .all : .subviews
            )
            .sensoryFeedback(.impact(weight: .light), trigger: isArmed) { _, armed in armed }
    }

    private var progress: CGFloat {
        min(1, max(0, offset / threshold))
    }
}
