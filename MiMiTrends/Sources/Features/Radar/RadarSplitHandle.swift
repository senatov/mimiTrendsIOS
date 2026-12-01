import SwiftUI

enum RadarSplitAxis {
    case columns
    case rows
}

struct RadarSplitHandle: View {
    let axis: RadarSplitAxis
    let value: Double
    let label: String
    let size: CGFloat
    let dragOffset: GestureState<CGFloat>
    let onFinish: (CGFloat) -> Void
    let onAdjust: (Int) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Color.clear
            Capsule()
                .fill(Color.blue.opacity(colorScheme == .dark ? 0.75 : 0.42))
                .frame(
                    width: axis == .columns ? 3 : 48,
                    height: axis == .columns ? 48 : 3
                )
            Image(systemName: axis == .columns ? "arrow.left.and.right" : "arrow.up.and.down")
                .font(.system(size: 10, weight: .regular))
                .foregroundStyle(.blue)
                .padding(5)
                .background(
                    TrendsColors.surface,
                    in: RoundedRectangle(cornerRadius: 6)
                )
        }
        .frame(
            width: axis == .columns ? size : nil,
            height: axis == .rows ? size : nil
        )
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .updating(dragOffset) { movement, offset, _ in
                    offset = translation(movement)
                }
                .onEnded { onFinish(translation($0)) }
        )
        #if os(macOS)
        .pointerStyle(axis == .columns ? .columnResize : .rowResize)
        #endif
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(Int(value * 100)) percent")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onAdjust(1)
            case .decrement: onAdjust(-1)
            @unknown default: break
            }
        }
    }

    private func translation(_ movement: DragGesture.Value) -> CGFloat {
        axis == .columns ? movement.translation.width : movement.translation.height
    }
}
