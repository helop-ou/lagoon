import SwiftUI

#if os(tvOS)
struct TVCheckmarkToggleLabel: View {
    let title: LocalizedStringKey
    let isOn: Bool

    var body: some View {
        HStack(spacing: Metrics.Space.xl) {
            Text(title)
            Spacer(minLength: Metrics.Space.xl)
            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .stateGlyph(isOn: isOn)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
