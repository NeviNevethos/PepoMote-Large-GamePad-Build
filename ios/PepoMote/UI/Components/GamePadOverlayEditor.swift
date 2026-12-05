import SwiftUI

enum GamePadOverlayControl: Hashable {
    case button(UInt32)
    case leftStick
    case rightStick
    case dpad

    var key: String {
        switch self {
        case .button(let bit): return String(bit)
        case .leftStick: return "leftStick"
        case .rightStick: return "rightStick"
        case .dpad: return "dpad"
        }
    }
}

struct GamePadOverlayPlacement: Codable, Equatable {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var scale: CGFloat = 1

    static let sizeRange: ClosedRange<CGFloat> = 0.6...1.5

    func offset(in canvas: CGSize) -> CGSize {
        CGSize(width: x * canvas.width, height: y * canvas.height)
    }

    func constrained(base: CGRect, canvas: CGSize) -> Self {
        guard canvas.width > 0, canvas.height > 44, !base.isEmpty else { return self }
        var result = self
        let reservedTop: CGFloat = 44
        let halfWidth = min(base.width * scale / 2, canvas.width / 2)
        let halfHeight = min(base.height * scale / 2, (canvas.height - reservedTop) / 2)
        let proposedX = base.midX + x * canvas.width
        let proposedY = base.midY + y * canvas.height
        result.x = (max(halfWidth, min(canvas.width - halfWidth, proposedX)) - base.midX) / canvas.width
        result.y = (max(reservedTop + halfHeight, min(canvas.height - halfHeight, proposedY)) - base.midY) / canvas.height
        return result
    }
}

final class GamePadOverlayEditor: ObservableObject {
    @Published private var placements: [String: GamePadOverlayPlacement]
    @Published var isEditing = false
    @Published var selected: GamePadOverlayControl?

    private static let key = "gamePadOverlayPlacements"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        placements = defaults.data(forKey: Self.key).flatMap {
            try? JSONDecoder().decode([String: GamePadOverlayPlacement].self, from: $0)
        } ?? [:]
    }

    func placement(for control: GamePadOverlayControl) -> GamePadOverlayPlacement {
        placements[control.key, default: .init()]
    }

    func set(_ placement: GamePadOverlayPlacement, for control: GamePadOverlayControl) {
        if placement == GamePadOverlayPlacement() {
            placements.removeValue(forKey: control.key)
        } else {
            placements[control.key] = placement
        }
    }

    func save() {
        guard let data = try? JSONEncoder().encode(placements) else { return }
        defaults.set(data, forKey: Self.key)
    }

    func reset() {
        placements.removeAll()
        selected = nil
        save()
    }

    func finish() {
        save()
        selected = nil
        isEditing = false
    }
}

struct GamePadOverlayContext {
    let editor: GamePadOverlayEditor
    let size: CGSize
}

private struct GamePadOverlayKey: EnvironmentKey {
    static let defaultValue: GamePadOverlayContext? = nil
}

extension EnvironmentValues {
    var gamePadOverlayContext: GamePadOverlayContext? {
        get { self[GamePadOverlayKey.self] }
        set { self[GamePadOverlayKey.self] = newValue }
    }
}

extension View {
    func editableGamePadControl(_ control: GamePadOverlayControl) -> some View {
        modifier(GamePadOverlayModifier(control: control))
    }
}

private struct GamePadOverlayModifier: ViewModifier {
    let control: GamePadOverlayControl
    @Environment(\.gamePadOverlayContext) private var context

    func body(content: Content) -> some View {
        if let context {
            GamePadOverlayItem(content: content, control: control, editor: context.editor, canvas: context.size)
        } else {
            content
        }
    }
}

private struct GamePadOverlayItem<Content: View>: View {
    let content: Content
    let control: GamePadOverlayControl
    @ObservedObject var editor: GamePadOverlayEditor
    let canvas: CGSize
    @State private var baseFrame = CGRect.zero
    @State private var dragStart: GamePadOverlayPlacement?

    var body: some View {
        let saved = editor.placement(for: control)
        let displayed = saved == .init() ? saved : saved.constrained(base: baseFrame, canvas: canvas)
        let offset = displayed.offset(in: canvas)
        if editor.isEditing {
            content
                .allowsHitTesting(false)
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(editor.selected == control ? Pepo.blue : .clear, lineWidth: 2)
                        .contentShape(Rectangle())
                        .gesture(editGesture(displayed))
                        .accessibilityLabel(tr("gamepad_edit_controls"))
                }
                .scaleEffect(displayed.scale)
                .offset(offset)
                .background(frameReader)
        } else if saved == .init() {
            content
        } else {
            content
                .scaleEffect(displayed.scale)
                .offset(offset)
                .background(frameReader)
        }
    }

    private var frameReader: some View {
        GeometryReader { geo in
            let frame = geo.frame(in: .named(PressRegistry.padSpace))
            Color.clear
                .onAppear { baseFrame = frame }
                .onChange(of: frame) { baseFrame = $0 }
        }
        .allowsHitTesting(false)
    }

    private func editGesture(_ displayed: GamePadOverlayPlacement) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(PressRegistry.padSpace))
            .onChanged { drag in
                guard canvas.width > 0, canvas.height > 0 else { return }
                if dragStart == nil {
                    dragStart = displayed
                    editor.selected = control
                }
                guard drag.translation != .zero, var placement = dragStart else { return }
                placement.x += drag.translation.width / canvas.width
                placement.y += drag.translation.height / canvas.height
                editor.set(placement.constrained(base: baseFrame, canvas: canvas), for: control)
            }
            .onEnded { _ in
                dragStart = nil
                editor.save()
            }
    }
}

struct GamePadOverlayEditBar: View {
    @ObservedObject var editor: GamePadOverlayEditor

    var body: some View {
        HStack(spacing: 12) {
            if let selected = editor.selected {
                Text(tr("gamepad_control_size"))
                    .pepoBody()
                Slider(value: size(for: selected), in: GamePadOverlayPlacement.sizeRange, step: 0.05) { changing in
                    if !changing { editor.save() }
                }
                .accessibilityLabel(tr("gamepad_control_size"))
                .frame(maxWidth: 160)
            } else {
                Text(tr("gamepad_edit_tip")).pepoBody()
            }
            Button(tr("gamepad_reset_layout"), action: editor.reset)
            Button(action: editor.finish) {
                Text(tr("gamepad_done_editing")).fontWeight(.semibold)
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Pepo.card, in: RoundedRectangle(cornerRadius: 12))
    }

    private func size(for control: GamePadOverlayControl) -> Binding<CGFloat> {
        Binding {
            editor.placement(for: control).scale
        } set: { value in
            var placement = editor.placement(for: control)
            placement.scale = value
            editor.set(placement, for: control)
        }
    }
}

struct GamePadToolButton: View {
    let symbol: String
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Pepo.text)
                .frame(width: 27, height: 27)
                .background(Pepo.card.opacity(0.85), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}
