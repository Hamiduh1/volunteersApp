import Foundation
import UIKit

enum WalletReceiptExportSupport {
    private static let companyName = "SoftSolutions Technologies"
    private static let companyWebsite = "softsolutionstech.com"
    private static let supportEmail = "support@softsolutionstech.com"

    static func transferReceiptPDFURL(for receipt: WalletTransferReceiptRecord) throws -> URL {
        let reference = receipt.reference ?? receipt.payoutRequestId ?? receipt.id
        let sections: [(String, [(String, String)])] = [
            statementSection(documentType: "Transfer receipt", reference: reference),
            (
                "Transfer",
                compactRows([
                    ("Reference", reference),
                    ("Status", receipt.title),
                    ("Date", formattedDate(receipt.createdAt)),
                    ("Updated", receipt.updatedAt.map(formattedDate)),
                    ("Transfer amount", "\(receipt.currency) \(formatMoney(receipt.amount))"),
                    ("Transfer fee", formattedOptionalAmount(receipt.transferFeeAmount, currency: receipt.transferFeeCurrency ?? receipt.currency)),
                    ("Total debit", formattedOptionalAmount(receipt.totalDebitAmount, currency: receipt.totalDebitCurrency ?? receipt.currency)),
                    ("Recipient gets", receipt.recipientGets)
                ])
            ),
            (
                "Recipient",
                compactRows([
                    ("Name", receipt.recipientName),
                    ("Country", receipt.recipientCountry),
                    ("Delivery", receipt.deliveryMethod),
                    ("Route", receipt.deliveryRoute),
                    ("Detail", receipt.recipientDetail)
                ])
            ),
            (
                "Customer",
                compactRows([
                    ("Transfer type", receipt.lane.title),
                    ("Funding", receipt.fundingMethod),
                    ("Name", receipt.customerName),
                    ("Email", receipt.customerEmail),
                    ("Phone", receipt.customerPhone)
                ])
            ),
            (
                "Status Message",
                compactRows([
                    ("Message", receipt.statusMessage)
                ])
            )
        ]

        return try renderPDF(
            filename: "softsolutions-receipt-\(safeFilenameComponent(reference)).pdf",
            title: "SoftSolutions Transfer Receipt",
            subtitle: receipt.lane.title,
            sections: sections
        )
    }

    static func activityReceiptPDFURL(for transaction: WalletTransactionRecord) throws -> URL {
        let reference = transaction.payoutRequestId ?? transaction.collectionRequestId ?? transaction.id
        let sections: [(String, [(String, String)])] = [
            statementSection(documentType: "Activity statement", reference: reference),
            (
                "Activity",
                compactRows([
                    ("Reference", reference),
                    ("Title", transaction.title),
                    ("Type", transaction.normalizedActivityTypeLabel),
                    ("Status", transaction.normalizedPayoutStatusLabel),
                    ("Date", transaction.createdAt.map(formattedDate)),
                    ("Amount", formattedSignedAmount(transaction.amount, includeSign: !transaction.isTransferFundingActivity)),
                    ("Source", transaction.source),
                    ("Route", transaction.destinationRoute)
                ])
            ),
            (
                "Recipient",
                compactRows([
                    ("Name", transaction.recipientName),
                    ("Country", transaction.recipientCountry),
                    ("Detail", transaction.beneficiaryPhone)
                ])
            ),
            (
                "Notes",
                compactRows([
                    ("Note", transaction.note),
                    ("Funding reference", transaction.collectionRequestId)
                ])
            )
        ]

        return try renderPDF(
            filename: "softsolutions-activity-\(safeFilenameComponent(reference)).pdf",
            title: "SoftSolutions Activity Receipt",
            subtitle: transaction.normalizedActivityTypeLabel,
            sections: sections
        )
    }

    @MainActor
    static func printPDF(at url: URL, jobName: String) {
        let printInfo = UIPrintInfo(dictionary: nil)
        printInfo.outputType = .general
        printInfo.jobName = jobName

        let controller = UIPrintInteractionController.shared
        controller.printInfo = printInfo
        controller.printingItem = url
        controller.present(animated: true)
    }

    private static func renderPDF(
        filename: String,
        title: String,
        subtitle: String,
        sections: [(String, [(String, String)])]
    ) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        let pageBounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let margin: CGFloat = 44
        let renderer = UIGraphicsPDFRenderer(bounds: pageBounds)

        try renderer.writePDF(to: url) { context in
            var y = margin

            func beginPageIfNeeded(_ requiredHeight: CGFloat) {
                if y + requiredHeight > pageBounds.maxY - margin {
                    context.beginPage()
                    y = margin
                }
            }

            func drawText(_ text: String, font: UIFont, color: UIColor = .label, spacing: CGFloat = 8) {
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineBreakMode = .byWordWrapping
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: color,
                    .paragraphStyle: paragraph
                ]
                let rect = CGRect(x: margin, y: y, width: pageBounds.width - (margin * 2), height: .greatestFiniteMagnitude)
                let measured = text.boundingRect(
                    with: rect.size,
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: attributes,
                    context: nil
                )
                beginPageIfNeeded(ceil(measured.height) + spacing)
                text.draw(
                    with: CGRect(x: margin, y: y, width: rect.width, height: ceil(measured.height) + 2),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: attributes,
                    context: nil
                )
                y += ceil(measured.height) + spacing
            }

            func drawDivider() {
                beginPageIfNeeded(14)
                UIColor.separator.setStroke()
                let path = UIBezierPath()
                path.move(to: CGPoint(x: margin, y: y))
                path.addLine(to: CGPoint(x: pageBounds.width - margin, y: y))
                path.lineWidth = 0.8
                path.stroke()
                y += 14
            }

            context.beginPage()
            drawText(companyName, font: .boldSystemFont(ofSize: 12), color: .secondaryLabel, spacing: 4)
            drawText(title, font: .boldSystemFont(ofSize: 22), spacing: 4)
            drawText("\(subtitle) | Generated \(formattedDate(Date()))", font: .systemFont(ofSize: 13), color: .secondaryLabel, spacing: 18)
            drawDivider()

            for (sectionTitle, rows) in sections {
                guard !rows.isEmpty else { continue }
                drawText(sectionTitle, font: .boldSystemFont(ofSize: 15), spacing: 10)
                for (label, value) in rows {
                    drawText("\(label): \(value)", font: .systemFont(ofSize: 12), spacing: 7)
                }
                y += 6
            }
        }

        return url
    }

    private static func statementSection(documentType: String, reference: String) -> (String, [(String, String)]) {
        (
            "Statement",
            compactRows([
                ("Company", companyName),
                ("Website", companyWebsite),
                ("Support", supportEmail),
                ("Statement date", formattedDate(Date())),
                ("Document", documentType),
                ("Reference", reference),
                ("Customer note", "For support, share the reference only. This customer receipt does not include payment partner API details.")
            ])
        )
    }

    private static func compactRows(_ rows: [(String, String?)]) -> [(String, String)] {
        rows.compactMap { label, value in
            guard let cleaned = clean(value) else { return nil }
            return (label, AppErrorMapper.neutralizingPartnerNames(cleaned))
        }
    }

    private static func clean(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func formattedOptionalAmount(_ amount: Double?, currency: String) -> String? {
        guard let amount else { return nil }
        return "\(currency) \(formatMoney(amount))"
    }

    private static func formattedSignedAmount(_ amount: Double, includeSign: Bool) -> String {
        let sign = includeSign ? (amount >= 0 ? "+" : "-") : ""
        return "\(sign)\(formatMoney(abs(amount)))"
    }

    private static func formatMoney(_ amount: Double) -> String {
        String(format: "%.2f", amount)
    }

    private static func formattedDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private static func safeFilenameComponent(_ value: String) -> String {
        let cleaned = value
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9_-]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
        return cleaned.isEmpty ? UUID().uuidString : cleaned
    }
}
