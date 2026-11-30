// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 Gabriele Carsana. See the NOTICE file for the additional terms.

import SwiftUI

/// One choice among a few, as one horizontal glass capsule (Gabriele, 30/11): the items side by side inside it, the
/// chosen one on an accent glass capsule that slides to it like the mode selector's (`ModePicker.slide`). As tall as
/// the panel's buttons. `selected` `nil` lights none (a hand-made mix): the capsule goes, and comes back at once.
struct GlassSegments<Item: Hashable>: View {
    let items: [Item]
    let selected: Item?
    var enabled = true
    /// Items that cannot be chosen now; the others stay as they are.
    var isEnabled: (Item) -> Bool = { _ in true }
    let title: (Item) -> String
    let onSelect: (Item) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The item the capsule is on; it follows `selected`, sliding.
    @State private var shown: Item?

    init(items: [Item], selected: Item?, enabled: Bool = true, isEnabled: @escaping (Item) -> Bool = { _ in true },
         title: @escaping (Item) -> String, onSelect: @escaping (Item) -> Void) {
        self.items = items
        self.selected = selected
        self.enabled = enabled
        self.isEnabled = isEnabled
        self.title = title
        self.onSelect = onSelect
        _shown = State(initialValue: selected)
    }

    /// The chosen capsule sits this far inside the outer one.
    private static var inset: CGFloat { 2 }

    var body: some View {
        ZStack {
            GeometryReader { geometry in
                let width = geometry.size.width / CGFloat(max(items.count, 1))
                if let shown, let index = items.firstIndex(of: shown) {
                    Capsule().fill(.clear)
                        .stelixGlass(in: Capsule(), tint: .accentColor)
                        .frame(width: width, height: geometry.size.height)
                        .offset(x: CGFloat(index) * width)
                }
            }
            .allowsHitTesting(false)
            HStack(spacing: 0) {
                ForEach(items, id: \.self) { item in
                    let chosen = item == shown
                    Button { onSelect(item) } label: {
                        Text(title(item))
                            .fontWeight(.medium)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundStyle(chosen ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(!isEnabled(item))
                    .opacity(isEnabled(item) ? 1 : 0.4)
                    .accessibilityAddTraits(item == selected ? .isSelected : [])
                }
            }
        }
        .padding(Self.inset)
        .frame(height: Tokens.buttonHeight)
        .stelixGlass(in: Capsule())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
        .onChange(of: selected) { old, new in
            // From none or to none there is nowhere to slide from: at once.
            if reduceMotion || old == nil || new == nil {
                shown = new
            } else {
                withAnimation(ModePicker.slide) { shown = new }
            }
        }
    }
}
