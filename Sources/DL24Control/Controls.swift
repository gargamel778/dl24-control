import DL24Core
import SwiftUI

/// A numeric field that shows the load's value as its placeholder and sends only on Set or Return.
struct ValueField: View {
    var label: String
    var unit: String
    var current: Double?
    var decimals: Int
    var enabled: Bool
    var width: CGFloat = 86
    var range: ClosedRange<Double>? = nil
    var onSet: (Double) -> Void
    @State private var text = ""
    @State private var invalid = false

    var body: some View {
        HStack(spacing: 6) {
            Text(label).foregroundStyle(Theme.dim).fixedSize()
            TextField(fmt(current, decimals), text: $text)
                .textFieldStyle(.roundedBorder)
                .frame(width: width)
                .font(.system(.body, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .onSubmit(apply)
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(invalid ? Theme.danger : .clear))
            Text(unit).foregroundStyle(Theme.dim).frame(minWidth: 14, alignment: .leading).fixedSize()
            Button("Set", action: apply).disabled(!enabled || text.isEmpty).fixedSize()
        }
        .fixedSize()
        .disabled(!enabled)
        .help(enabled ? "Type a value and press Set or Return. The field's grey value is what the load reports."
                      : "Not available on this link, or not connected.")
    }

    private func apply() {
        let t = text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        guard let v = Double(t), v.isFinite, v >= 0, range.map({ $0.contains(v) }) ?? true else {
            invalid = true
            return
        }
        invalid = false
        onSet(v)
        text = ""
    }
}

/// A read-only value with a label.
struct ReadValue: View {
    var label: String
    var value: String
    var unit: String = ""
    var body: some View {
        HStack(spacing: 6) {
            Text(label).foregroundStyle(Theme.dim)
            Text(value).font(.system(.body, design: .monospaced)).foregroundStyle(.white)
            if !unit.isEmpty { Text(unit).foregroundStyle(Theme.dim) }
        }
    }
}

/// The load switch: shows the state the load reports, switches only on a click.
struct LoadButton: View {
    @Environment(LoadModel.self) private var model
    var body: some View {
        let on = model.readings.loadOn
        Button {
            model.switchLoad(!on)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "power")
                Text(on ? "ON" : "OFF").font(.system(size: 17, weight: .bold, design: .rounded))
            }
            .frame(width: 104, height: 34)
            .foregroundStyle(.white)
            .background(Capsule().fill(on ? Theme.ok : Theme.off))
            .overlay(Capsule().strokeBorder(.white.opacity(0.35)))
        }
        .buttonStyle(.plain)
        .disabled(!model.can(.load))
        .help(on ? "The load is sinking current. Click to switch it off."
                 : "The load is off. Click to switch it on with the set value shown.")
    }
}

/// The notice above the live view: what to do at the load, or what it did.
struct NoticeBanner: View {
    @Environment(LoadModel.self) private var model
    var notice: LoadModel.Notice

    var body: some View {
        let color = notice.style == .action ? Theme.energy : Theme.danger
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: notice.style == .action ? "hand.point.up.left.fill" : "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(color)
            Text(notice.text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button {
                model.notice = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.dim)
            .help("Hide")
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(color.opacity(0.14)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(color.opacity(0.8)))
    }
}

/// Mode switching, with a warning when the load is on (switching can drop it).
struct ModeSwitcher: ViewModifier {
    @Environment(LoadModel.self) private var model
    @Binding var pending: LoadMode?
    var then: () -> Void = {}

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Switch to \(pending?.title ?? "") while the load is on?",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })
        ) {
            Button("Switch mode") {
                if let m = pending { model.selectMode(m); then() }
                pending = nil
            }
            Button("Cancel", role: .cancel) { pending = nil }
        } message: {
            Text("The load applies the new mode's own set value at once, and the change can drop the running load.")
        }
    }
}

extension LoadModel {
    /// Mode choice from a click: no command when the mode is already active; asks first when the load is on.
    func requestMode(_ m: LoadMode, pending: inout LoadMode?) -> Bool {
        if settings.mode == m { return true }
        if readings.loadOn {
            pending = m
            return false
        }
        selectMode(m)
        return true
    }
}
