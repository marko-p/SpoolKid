import SwiftUI

/// Segmented capacity meter for the OpenPrintTag write flow: NFC-V / Material / URL /
/// Printer countdown (or Printer area) / Free against a nominal ICODE SLIX2 budget.
/// Advisory only.
struct TagCapacityGaugeView: View {
    let breakdown: TagCapacityEstimator.Breakdown

    private var readout: String {
        breakdown.fits
            ? String(localized: "\(breakdown.total) / \(breakdown.capacity) B", comment: "Write Tag, tag capacity gauge readout: bytes used out of bytes available. First %lld is the bytes used; second %lld the tag's capacity; B is bytes.")
            : String(localized: "\(breakdown.total) / \(breakdown.capacity) B · \(breakdown.over) over", comment: "Write Tag, tag capacity gauge readout when the data does not fit. First %lld is the bytes needed; second %lld the tag's capacity; third %lld how many bytes over; B is bytes.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Tag capacity · ICODE SLIX2")
                    .font(.subheadline)
                Spacer()
                Text(readout)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(breakdown.fits ? Color.secondary : Color.red)
            }

            GeometryReader { geo in
                let scale = Double(breakdown.fits ? breakdown.capacity : breakdown.total)
                let width = geo.size.width
                HStack(spacing: 0) {
                    bar(width * ratio(breakdown.overhead, scale), Color(.systemGray))
                    bar(width * ratio(breakdown.material, scale), .teal)
                    bar(width * ratio(breakdown.url, scale), .indigo)
                    bar(width * ratio(breakdown.aux, scale), .orange)
                }
            }
            .frame(height: 12)
            .background(Color(.tertiarySystemFill))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
            )

            legend
        }
        .padding(.vertical, 2)
    }

    private func ratio(_ bytes: Int, _ scale: Double) -> Double {
        scale > 0 ? min(1, Double(bytes) / scale) : 0
    }

    private func bar(_ width: CGFloat, _ color: Color) -> some View {
        Rectangle().fill(color).frame(width: max(0, width))
    }

    /// Wraps onto a second row: with the countdown segment the legend is wider
    /// than a phone.
    private var legend: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)],
                  alignment: .leading, spacing: 4) {
            legendItem(Color(.systemGray), "NFC-V", breakdown.overhead)
            legendItem(.teal, String(localized: "Material", comment: "Tag capacity gauge legend: bytes used by the filament data on the tag. A number and B (bytes) follow."), breakdown.material)
            if breakdown.url > 0 {
                legendItem(.indigo, "URL", breakdown.url)
            }
            if breakdown.aux > 0 {
                // Only a layout that also wrote a length lets the printer count
                // down; the region is written either way.
                legendItem(.orange, breakdown.countsDown
                    ? String(localized: "Printer countdown", comment: "Tag capacity gauge legend: bytes the printer rewrites to count down the remaining length. A number and B (bytes) follow.")
                    : String(localized: "Printer area", comment: "Tag capacity gauge legend: bytes reserved for the printer's own data. A number and B (bytes) follow."), breakdown.aux)
            }
            if breakdown.fits {
                legendItem(Color(.tertiarySystemFill), String(localized: "Free", comment: "Tag capacity gauge legend: bytes still free on the tag. A number and B (bytes) follow."), breakdown.free)
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    private func legendItem(_ color: Color, _ label: String, _ bytes: Int) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2)
                .fill(color)
                .frame(width: 9, height: 9)
                .overlay(RoundedRectangle(cornerRadius: 2)
                    .stroke(Color.primary.opacity(0.15), lineWidth: 0.5))
            Text("\(label) \(bytes) B", comment: "Tag capacity gauge legend entry. First %@ is the already translated segment name (for example Free), second %lld is the byte count; B means bytes.")
        }
    }
}

#Preview {
    Form {
        Section("Tag capacity") {
            TagCapacityGaugeView(breakdown: .init(material: 100, url: 27, overhead: 31, capacity: 304, aux: 35, countsDown: true))
            TagCapacityGaugeView(breakdown: .init(material: 100, url: 27, overhead: 31, capacity: 304, aux: 35))
            TagCapacityGaugeView(breakdown: .init(material: 260, url: 40, overhead: 31, capacity: 304))
        }
    }
}
