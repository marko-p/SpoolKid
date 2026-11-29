import SwiftUI

struct OCRConfidenceBadge: View {
    let confidence: OCRFieldConfidence
    
    var body: some View {
        Text(label)
            .font(.caption2.bold())
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(backgroundColor.opacity(0.2))
            .foregroundColor(backgroundColor)
            .clipShape(Capsule())
    }
    
    private var label: String {
        switch confidence {
        case .high: String(localized: "High", comment: "Badge on a label-scan field: the recognized value is very likely correct.")
        case .medium: String(localized: "Medium", comment: "Badge on a label-scan field: the recognized value is probably correct.")
        case .low: String(localized: "Low", comment: "Badge on a label-scan field: the recognized value is uncertain.")
        case .none: String(localized: "None", comment: "Badge on a label-scan field: nothing was recognized for this field. Also the Spoolman connection form option for no authentication.")
        }
    }

    private var backgroundColor: Color {
        switch confidence {
        case .high: return .green
        case .medium: return .yellow
        case .low: return .red
        case .none: return .gray
        }
    }
}

#Preview {
    VStack {
        OCRConfidenceBadge(confidence: .high)
        OCRConfidenceBadge(confidence: .medium)
        OCRConfidenceBadge(confidence: .low)
        OCRConfidenceBadge(confidence: .none)
    }
    .padding()
}
