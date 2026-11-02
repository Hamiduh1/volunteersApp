import CoreImage
import FoundationModels
import UIKit
import Vision

struct MarketplacePhotoInsight: Equatable {
    let labels: [String]
    let category: String?
    let suggestedTitle: String?
}

nonisolated enum MarketplaceListingAssistantError: LocalizedError {
    case noSubject
    case unreadableImage

    var errorDescription: String? {
        switch self {
        case .noSubject:
            return "We couldn't find a clear item in this photo. Try a photo with the item in the middle."
        case .unreadableImage:
            return "This photo couldn't be processed."
        }
    }
}

/// Listing help that runs entirely on the device: Vision for object labels and subject lifting, and the
/// system language model (Apple Intelligence devices only) for wording.
enum MarketplaceListingAssistant {
    static var canWrite: Bool {
        SystemLanguageModel.default.isAvailable
    }

    nonisolated private static let ignoredLabels: Set<String> = [
        "structure", "indoor", "outdoor", "material", "textile", "wood processed", "wood natural", "people",
        "adult", "wall", "floor", "room", "interior room", "interior shop", "machine", "sky", "grass", "plant",
        "art", "document", "hand", "liquid", "paper", "container", "consumer electronics", "tool", "equipment",
        "household item", "decoration", "pattern", "light", "shelf unit"
    ]

    nonisolated private static let categoryKeywords: [(category: String, keywords: [String])] = [
        ("Electronics", [
            "computer", "laptop", "phone", "telephone", "television", "monitor", "screen", "camera", "headphones",
            "headset", "speaker", "keyboard", "console", "tablet", "printer", "router", "watch", "drone",
            "microphone", "electronics", "gadget", "projector", "game controller"
        ]),
        ("Furniture", [
            "chair", "sofa", "couch", "table", "desk", "dresser", "bed", "cabinet", "bookcase", "bench", "stool",
            "wardrobe", "nightstand", "furniture", "drawer", "ottoman", "armchair", "crib"
        ]),
        ("Clothing", [
            "shirt", "dress", "jacket", "coat", "shoe", "sneaker", "boot", "jeans", "pants", "sweater", "hoodie",
            "skirt", "hat", "cap", "clothing", "apparel", "handbag", "purse", "suit", "sandal", "scarf"
        ]),
        ("Books", ["book", "novel", "magazine", "comic", "textbook"]),
        ("Home Goods", [
            "lamp", "plate", "cup", "mug", "vase", "pillow", "cushion", "rug", "carpet", "pot", "pan", "kettle",
            "blender", "mirror", "clock", "candle", "curtain", "blanket", "bowl", "utensil", "kitchen", "appliance",
            "vacuum", "fan", "basket", "frame"
        ])
    ]

    static func analyze(imageData: Data, condition: MarketplaceCondition?) async -> MarketplacePhotoInsight {
        let labels = await Task.detached(priority: .userInitiated) { classify(imageData) }.value
        let category = category(for: labels)
        var title: String?
        if canWrite, !labels.isEmpty {
            title = await writeTitle(labels: labels, category: category, condition: condition)
        }
        if title == nil, let label = labels.first {
            let base = label.capitalized
            title = condition.map { "\(base) – \($0.title)" } ?? base
        }
        return MarketplacePhotoInsight(labels: labels, category: category, suggestedTitle: title)
    }

    static func draftDescription(title: String, category: String, condition: MarketplaceCondition?) async -> String? {
        guard canWrite else { return nil }
        let session = LanguageModelSession(instructions: """
        You write short, honest descriptions for second-hand items listed on a local community marketplace.
        Use plain sentences. Never invent brands, sizes, dimensions, model numbers or accessories.
        """)
        let conditionText = condition.map { "\($0.title) (\($0.detail.lowercased()))" } ?? "not stated"
        let prompt = """
        Item: \(title)
        Category: \(category)
        Condition: \(conditionText)
        Write two or three sentences describing the item and its condition, and invite buyers to message with questions.
        """
        guard let response = try? await session.respond(to: prompt) else { return nil }
        let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(600))
    }

    /// Lifts the main subject onto a plain white background, the way studio product photos look.
    static func cleanBackground(imageData: Data) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            guard let source = UIImage(data: imageData), let cgImage = uprightCGImage(source) else {
                throw MarketplaceListingAssistantError.unreadableImage
            }
            let request = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try handler.perform([request])
            guard let observation = request.results?.first, !observation.allInstances.isEmpty else {
                throw MarketplaceListingAssistantError.noSubject
            }
            let maskedBuffer = try observation.generateMaskedImage(
                ofInstances: observation.allInstances,
                from: handler,
                croppedToInstancesExtent: false
            )
            let subject = CIImage(cvPixelBuffer: maskedBuffer)
            let background = CIImage(color: .white).cropped(to: subject.extent)
            let composed = subject.composited(over: background)
            guard let output = CIContext().createCGImage(composed, from: composed.extent),
                  let jpeg = UIImage(cgImage: output).jpegData(compressionQuality: 0.85) else {
                throw MarketplaceListingAssistantError.unreadableImage
            }
            return jpeg
        }.value
    }

    nonisolated private static func classify(_ imageData: Data) -> [String] {
        guard let image = UIImage(data: imageData), let cgImage = uprightCGImage(image) else { return [] }
        let request = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        guard (try? handler.perform([request])) != nil else { return [] }
        var seen = Set<String>()
        return (request.results ?? [])
            .filter { $0.confidence >= 0.2 }
            .map { $0.identifier.replacingOccurrences(of: "_", with: " ").lowercased() }
            .filter { !ignoredLabels.contains($0) && seen.insert($0).inserted }
            .prefix(6)
            .map { $0 }
    }

    nonisolated private static func category(for labels: [String]) -> String? {
        for label in labels {
            for entry in categoryKeywords where entry.keywords.contains(where: { label.contains($0) }) {
                return entry.category
            }
        }
        return nil
    }

    private static func writeTitle(labels: [String], category: String?, condition: MarketplaceCondition?) async -> String? {
        let session = LanguageModelSession(instructions: """
        You write titles for second-hand marketplace listings. Reply with the title only: at most six words, \
        Title Case, no quotes, no emojis, and no brand names.
        """)
        var prompt = "Objects seen in the photo, most likely first: \(labels.joined(separator: ", ")).\n"
        if let category { prompt += "Category: \(category).\n" }
        if let condition { prompt += "Condition: \(condition.title).\n" }
        prompt += "Write the listing title."
        guard let response = try? await session.respond(to: prompt) else { return nil }
        let firstLine = response.content
            .components(separatedBy: .newlines)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        let cleaned = firstLine
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’*#").union(.whitespaces))
        return cleaned.isEmpty ? nil : String(cleaned.prefix(60))
    }

    nonisolated private static func uprightCGImage(_ image: UIImage) -> CGImage? {
        if image.imageOrientation == .up { return image.cgImage }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = image.scale
        let rendered = UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
        return rendered.cgImage
    }
}
