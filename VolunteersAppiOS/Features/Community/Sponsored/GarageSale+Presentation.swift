import SwiftUI
import CoreLocation
import FirebaseCore

enum GarageSaleType: String, CaseIterable, Identifiable {
    case garage = "GARAGE"
    case yard = "YARD"
    case moving = "MOVING"
    case estate = "ESTATE"
    case multiFamily = "MULTI_FAMILY"
    case community = "COMMUNITY"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .garage: return "Garage sale"
        case .yard: return "Yard sale"
        case .moving: return "Moving sale"
        case .estate: return "Estate sale"
        case .multiFamily: return "Multi-family"
        case .community: return "Community sale"
        }
    }

    var pickerSubtitle: String {
        switch self {
        case .garage: return "Clearing out the house or garage"
        case .yard: return "Outdoor sale at home"
        case .moving: return "Everything must go before a move"
        case .estate: return "A whole household, often over days"
        case .multiFamily: return "A few households selling together"
        case .community: return "A street, school or church sale"
        }
    }

    var iconName: String {
        switch self {
        case .garage: return "door.garage.closed"
        case .yard: return "leaf.fill"
        case .moving: return "shippingbox.fill"
        case .estate: return "building.columns.fill"
        case .multiFamily: return "person.3.fill"
        case .community: return "signpost.right.fill"
        }
    }

    var tint: Color {
        switch self {
        case .garage: return .green
        case .yard: return .mint
        case .moving: return .orange
        case .estate: return .brown
        case .multiFamily: return .teal
        case .community: return .purple
        }
    }
}

enum GarageCategory: String, CaseIterable, Identifiable {
    case furniture = "FURNITURE"
    case clothing = "CLOTHING"
    case kids = "KIDS"
    case electronics = "ELECTRONICS"
    case appliances = "APPLIANCES"
    case kitchen = "KITCHEN"
    case tools = "TOOLS"
    case books = "BOOKS"
    case sports = "SPORTS"
    case decor = "DECOR"
    case antiques = "ANTIQUES"
    case free = "FREE"

    static let selectionLimit = 8

    var id: String { rawValue }

    var title: String {
        switch self {
        case .furniture: return "Furniture"
        case .clothing: return "Clothing"
        case .kids: return "Kids & toys"
        case .electronics: return "Electronics"
        case .appliances: return "Appliances"
        case .kitchen: return "Kitchen"
        case .tools: return "Tools"
        case .books: return "Books & media"
        case .sports: return "Sports"
        case .decor: return "Home décor"
        case .antiques: return "Antiques"
        case .free: return "Free stuff"
        }
    }

    var iconName: String {
        switch self {
        case .furniture: return "sofa.fill"
        case .clothing: return "tshirt.fill"
        case .kids: return "teddybear.fill"
        case .electronics: return "tv.fill"
        case .appliances: return "washer.fill"
        case .kitchen: return "fork.knife"
        case .tools: return "wrench.and.screwdriver.fill"
        case .books: return "books.vertical.fill"
        case .sports: return "figure.run"
        case .decor: return "lamp.table.fill"
        case .antiques: return "hourglass"
        case .free: return "gift.fill"
        }
    }
}

enum GaragePaymentOption: String, CaseIterable, Identifiable {
    case cash = "CASH"
    case inAppCard = "IN_APP_CARD"
    case mobileMoney = "MOBILE_MONEY"
    case bankTransfer = "BANK_TRANSFER"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cash: return "Cash"
        case .inAppCard: return "Card in app"
        case .mobileMoney: return "Mobile money"
        case .bankTransfer: return "Bank transfer"
        }
    }

    var iconName: String {
        switch self {
        case .cash: return "banknote.fill"
        case .inAppCard: return "creditcard.fill"
        case .mobileMoney: return "iphone"
        case .bankTransfer: return "building.columns"
        }
    }
}

/// Where a dated sale is right now. Daily hours are the time of day on `startsAt` (opening) and `endsAt` (closing).
enum GarageSaleTiming: Equatable {
    case openNow(closesAt: Date)
    case laterToday(opensAt: Date)
    case upcoming(opensAt: Date)
    case ended
    case undated

    var isLive: Bool {
        if case .openNow = self { return true }
        return false
    }

    var isEnded: Bool { self == .ended }

    var tint: Color {
        switch self {
        case .openNow: return .green
        case .laterToday: return .orange
        case .upcoming: return .blue
        case .ended, .undated: return .secondary
        }
    }

    var label: String? {
        switch self {
        case .openNow(let closes):
            return "Open now · until \(closes.formatted(date: .omitted, time: .shortened))"
        case .laterToday(let opens):
            return "Today · opens \(opens.formatted(date: .omitted, time: .shortened))"
        case .upcoming(let opens):
            return "\(GarageSaleTiming.dayLabel(for: opens)) · \(opens.formatted(date: .omitted, time: .shortened))"
        case .ended:
            return "Ended"
        case .undated:
            return nil
        }
    }

    var shortLabel: String? {
        switch self {
        case .openNow: return "Open now"
        case .laterToday: return "Today"
        case .upcoming(let opens): return GarageSaleTiming.dayLabel(for: opens)
        case .ended: return "Ended"
        case .undated: return nil
        }
    }

    static func dayLabel(for date: Date, calendar: Calendar = .current) -> String {
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: Date()), to: calendar.startOfDay(for: date)).day ?? 0
        if days >= 0 && days < 7 {
            return date.formatted(.dateTime.weekday(.wide))
        }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}

enum GarageWhenFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case today = "Today"
    case weekend = "This weekend"
    case upcoming = "Upcoming"
    case saved = "Saved"

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .today: return "sun.max.fill"
        case .weekend: return "calendar"
        case .upcoming: return "calendar.badge.clock"
        case .saved: return "bookmark.fill"
        }
    }
}

struct GarageSaleDraft {
    var saleType: GarageSaleType
    var title: String
    var description: String
    var shopName: String
    var contactName: String
    var contactPhone: String
    var contactEmail: String
    var address: String
    var city: String
    var state: String
    var postalCode: String
    var latitude: Double?
    var longitude: Double?
    var startsAt: Date
    var endsAt: Date
    var categories: [GarageCategory]
    var paymentOptions: [GaragePaymentOption]
    var notes: String
}

/// Saved sales live on the device; the list is a comma-separated string so it fits `@AppStorage`.
enum GarageSavedSales {
    static let storageKey = "sponsored.garage.savedSaleIds"

    static func ids(from raw: String) -> Set<String> {
        Set(raw.split(separator: ",").map(String.init).filter { !$0.isEmpty })
    }

    static func toggling(_ id: String, in raw: String) -> String {
        var set = ids(from: raw)
        if set.contains(id) { set.remove(id) } else { set.insert(id) }
        return set.sorted().joined(separator: ",")
    }
}

extension GarageSaleRecord {
    var garageType: GarageSaleType {
        GarageSaleType(rawValue: (saleType ?? "").uppercased()) ?? .garage
    }

    var garageCategories: [GarageCategory] {
        (categories ?? []).compactMap { GarageCategory(rawValue: $0.uppercased()) }
    }

    var garagePaymentOptions: [GaragePaymentOption] {
        (paymentOptions ?? []).compactMap { GaragePaymentOption(rawValue: $0.uppercased()) }
    }

    /// Older listings didn't say how they take payment, and they always offered in-app checkout.
    var acceptsInAppCard: Bool {
        let options = garagePaymentOptions
        return options.isEmpty || options.contains(.inAppCard)
    }

    var garageNotes: String? {
        let clean = (notes ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : clean
    }

    var isEndedByOwner: Bool {
        (status ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "ENDED"
    }

    func timing(now: Date = Date(), calendar: Calendar = .current) -> GarageSaleTiming {
        if isEndedByOwner { return .ended }
        guard let start = startsAt?.dateValue(), let end = endsAt?.dateValue(), end > start else { return .undated }
        if now >= end { return .ended }

        let openParts = calendar.dateComponents([.hour, .minute], from: start)
        let closeParts = calendar.dateComponents([.hour, .minute], from: end)
        let openMinutes = (openParts.hour ?? 0) * 60 + (openParts.minute ?? 0)
        let closeMinutes = (closeParts.hour ?? 0) * 60 + (closeParts.minute ?? 0)

        // Overnight or same-time hours can't be split per day; treat the sale as one continuous window.
        guard closeMinutes > openMinutes else {
            if now < start {
                return calendar.isDateInToday(start) ? .laterToday(opensAt: start) : .upcoming(opensAt: start)
            }
            return .openNow(closesAt: end)
        }

        var day = max(calendar.startOfDay(for: start), calendar.startOfDay(for: now))
        let lastDay = calendar.startOfDay(for: end)
        while day <= lastDay {
            guard let open = calendar.date(byAdding: .minute, value: openMinutes, to: day),
                  let close = calendar.date(byAdding: .minute, value: closeMinutes, to: day) else { break }
            if now < open {
                return calendar.isDateInToday(open) ? .laterToday(opensAt: open) : .upcoming(opensAt: open)
            }
            if now < close { return .openNow(closesAt: close) }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return .ended
    }

    /// The day shown on the calendar block: today while it's running, otherwise the next sale day.
    func garageCalendarDate(now: Date = Date()) -> Date? {
        switch timing(now: now) {
        case .openNow: return now
        case .laterToday(let opens), .upcoming(let opens): return opens
        case .ended: return endsAt?.dateValue()
        case .undated: return nil
        }
    }

    var garageScheduleText: String? {
        guard let start = startsAt?.dateValue(), let end = endsAt?.dateValue() else { return nil }
        let calendar = Calendar.current
        let hours = "\(start.formatted(date: .omitted, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened))"
        if calendar.isDate(start, inSameDayAs: end) {
            return "\(start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) · \(hours)"
        }
        let first = start.formatted(.dateTime.weekday(.abbreviated).day())
        let last = end.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return "\(first) – \(last) · \(hours) daily"
    }

    var garageSaleDayCount: Int {
        guard let start = startsAt?.dateValue(), let end = endsAt?.dateValue() else { return 0 }
        let calendar = Calendar.current
        return (calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: end)).day ?? 0) + 1
    }

    func occurs(on day: Date, calendar: Calendar = .current) -> Bool {
        guard let start = startsAt?.dateValue(), let end = endsAt?.dateValue() else { return false }
        let target = calendar.startOfDay(for: day)
        return target >= calendar.startOfDay(for: start) && target <= calendar.startOfDay(for: end)
    }

    func matches(_ filter: GarageWhenFilter, savedIds: Set<String>, now: Date = Date()) -> Bool {
        let timing = timing(now: now)
        switch filter {
        case .all:
            return true
        case .saved:
            return savedIds.contains(sponsoredStableRowId)
        case .today:
            switch timing {
            case .openNow, .laterToday: return true
            default: return false
            }
        case .upcoming:
            if case .upcoming = timing { return true }
            return false
        case .weekend:
            guard !timing.isEnded, timing != .undated else { return false }
            return GarageSaleRecord.comingWeekendDays(from: now).contains { occurs(on: $0) }
        }
    }

    /// Saturday and Sunday of this weekend, or the next one on weekdays. On Sunday only today is left.
    static func comingWeekendDays(from now: Date, calendar: Calendar = .current) -> [Date] {
        let today = calendar.startOfDay(for: now)
        let weekday = calendar.component(.weekday, from: today)
        if weekday == 1 { return [today] }
        let daysToSaturday = (7 - weekday) % 7
        guard let saturday = calendar.date(byAdding: .day, value: daysToSaturday, to: today),
              let sunday = calendar.date(byAdding: .day, value: 1, to: saturday) else { return [] }
        return [saturday, sunday]
    }

    /// Live sales first, then the soonest to open, then undated listings by newest.
    static func timelineOrder(_ lhs: GarageSaleRecord, _ rhs: GarageSaleRecord, now: Date = Date()) -> Bool {
        func rank(_ sale: GarageSaleRecord) -> (Int, TimeInterval) {
            switch sale.timing(now: now) {
            case .openNow(let closes): return (0, closes.timeIntervalSince1970)
            case .laterToday(let opens): return (1, opens.timeIntervalSince1970)
            case .upcoming(let opens): return (2, opens.timeIntervalSince1970)
            case .undated: return (3, -(sale.timestamp?.dateValue().timeIntervalSince1970 ?? 0))
            case .ended: return (4, -(sale.endsAt?.dateValue().timeIntervalSince1970 ?? 0))
            }
        }
        let a = rank(lhs)
        let b = rank(rhs)
        return a.0 != b.0 ? a.0 < b.0 : a.1 < b.1
    }

    var garageCoordinate: CLLocation? {
        guard let lat = latitude, let lng = longitude, !(lat == 0 && lng == 0),
              (-90...90).contains(lat), (-180...180).contains(lng) else { return nil }
        return CLLocation(latitude: lat, longitude: lng)
    }

    func distanceText(from origin: CLLocation?) -> String? {
        guard let origin, let here = garageCoordinate else { return nil }
        let meters = origin.distance(from: here)
        let measurement = Measurement(value: meters, unit: UnitLength.meters)
        return measurement.formatted(.measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0...1))))
    }

    var garageDirectionsURL: URL? {
        if let here = garageCoordinate {
            return URL(string: "https://maps.apple.com/?daddr=\(here.coordinate.latitude),\(here.coordinate.longitude)")
        }
        let address = sponsoredAddressLine
        guard !address.isEmpty,
              let encoded = address.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return nil }
        return URL(string: "https://maps.apple.com/?daddr=\(encoded)")
    }

    var garageAreaLine: String? {
        let parts = [city, state]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    var garageCallURL: URL? {
        let digits = (contactPhone ?? "").filter { "0123456789+".contains($0) }
        guard digits.filter(\.isNumber).count >= 7 else { return nil }
        return URL(string: "tel://\(digits)")
    }

    var garageShareText: String {
        var lines = ["\(garageType.title): \(title ?? "Garage sale")"]
        if let schedule = garageScheduleText { lines.append(schedule) }
        if !sponsoredAddressLine.isEmpty { lines.append(sponsoredAddressLine) }
        if !garageCategories.isEmpty { lines.append(garageCategories.map(\.title).joined(separator: ", ")) }
        lines.append("Shared from Volunteers App")
        return lines.joined(separator: "\n")
    }

    var garageSearchText: String {
        ([
            title, description, shopName, contactName, address, city, state, postalCode, notes,
            garageType.title
        ].compactMap { $0 } + garageCategories.map(\.title))
            .joined(separator: " ")
            .lowercased()
    }

    var garagePhotos: [GarageSaleMediaRecord] {
        normalizedSponsoredMedia.filter { $0.marketplaceNormalizedType != "document" }
    }
}

/// Calendar-style day block used on garage cards and the detail header.
struct GarageDateBlock: View {
    let sale: GarageSaleRecord
    var size: CGFloat = 52

    var body: some View {
        let timing = sale.timing()
        let tint = timing.isEnded ? Color.secondary : sale.garageType.tint
        VStack(spacing: 0) {
            if let date = sale.garageCalendarDate() {
                Text(date.formatted(.dateTime.month(.abbreviated)).uppercased())
                    .font(.system(size: size * 0.2, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)
                    .background(tint)
                Text(date.formatted(.dateTime.day()))
                    .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .frame(maxHeight: .infinity)
            } else {
                Image(systemName: sale.garageType.iconName)
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: size, height: size)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                .stroke(tint.opacity(0.35), lineWidth: 1)
        )
        .accessibilityHidden(true)
    }
}

struct GarageTimingBadge: View {
    let timing: GarageSaleTiming
    var compact = false

    var body: some View {
        if let text = compact ? timing.shortLabel : timing.label {
            HStack(spacing: 4) {
                if timing.isLive {
                    Circle().fill(Color.green).frame(width: 6, height: 6)
                }
                Text(text)
            }
            .font(.caption2.weight(.bold))
            .foregroundStyle(timing.isLive ? Color.green : timing.tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(timing.tint.opacity(0.14), in: Capsule())
        }
    }
}
