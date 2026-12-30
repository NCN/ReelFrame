import SwiftUI
import AppKit

extension Color {
    static let mintFrame = Color(nsColor: .frameMint)
    static let coral = Color(nsColor: .recordRed)
    static let faint = Color.white.opacity(0.58)
    static let graphite = Color(red: 0.083, green: 0.091, blue: 0.11)
    static let field = Color.white.opacity(0.055)
}

struct Mark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(Color.mintFrame.opacity(0.12))
            Image(systemName: "viewfinder").font(.system(size: 25, weight: .medium)).foregroundStyle(Color.mintFrame)
            Circle().fill(Color.coral).frame(width: 10, height: 10)
        }.frame(width: 38, height: 38)
    }
}

private struct FormatButton: View {
    let format: Format
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        let size = format.resolution ?? CGSize(width: 24, height: 19)
        let factor = 26 / max(size.width, size.height)
        let tone = selected ? Color.mintFrame : Color.white.opacity(0.72)
        return Button(action: choose) {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(tone.opacity(selected ? 0.23 : 0.04))
                    .overlay {
                        RoundedRectangle(cornerRadius: 3)
                            .stroke(tone, style: StrokeStyle(lineWidth: 1.5, dash: format == .free ? [4, 3] : []))
                    }
                    .frame(width: size.width * factor, height: size.height * factor)
                    .frame(height: 29)
                Text(format.rawValue).font(.system(size: 12, weight: .semibold)).foregroundStyle(tone)
            }
            .frame(maxWidth: .infinity).frame(height: 70)
            .background(selected ? Color.mintFrame.opacity(0.10) : .field, in: RoundedRectangle(cornerRadius: 11))
            .overlay {
                RoundedRectangle(cornerRadius: 11)
                    .stroke(selected ? Color.mintFrame.opacity(0.92) : Color.white.opacity(0.075), lineWidth: 1.2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("\(format.title), \(format.rawValue)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(format.title)
    }
}

private struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.68 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
    }
}

private struct DeviceRow: View {
    let symbol: String
    let title: String
    let options: [DeviceChoice]
    @Binding var selected: String
    let refresh: () -> Void
    private var selection: String {
        if selected.isEmpty { return "System default" }
        if selected == Sources.off { return "Off" }
        return options.first(where: { $0.id == selected })?.name ?? "Device unavailable"
    }
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(Color.faint)
            Text(title).fontWeight(.medium)
            Spacer()
            Menu {
                Picker(title, selection: $selected) {
                    Text("System default").tag("")
                    ForEach(options) { device in Text(device.name).tag(device.id) }
                    if !selected.isEmpty && selected != Sources.off && !options.contains(where: { $0.id == selected }) {
                        Text("Device unavailable").tag(selected).disabled(true)
                    }
                    Text("Off").tag(Sources.off)
                }.pickerStyle(.inline)
                Divider()
                Button("Refresh devices", action: refresh)
            } label: {
                HStack(spacing: 7) {
                    Text(selection).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(Color.white.opacity(0.72))
                .frame(maxWidth: 215, alignment: .trailing)
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 215, alignment: .trailing)
        }
        .frame(height: 42)
    }
}

struct SetupView: View {
    @ObservedObject var studio: Studio

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                Mark()
                Text("ReelFrame").font(.system(size: 23, weight: .semibold, design: .rounded))
                Spacer()
                if let url = studio.recent {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } label: {
                        Label("Show last take", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.mintFrame)
                    }.buttonStyle(.plain).help(url.path)
                }
            }
            .padding(.bottom, 24)
            HStack {
                Text(studio.format.title).font(.system(size: 14, weight: .semibold))
                Spacer()
                Text((studio.format.resolution?.dimensions ?? "Original ratio") + "   ·   30 fps")
                    .font(.system(size: 12).monospacedDigit()).foregroundStyle(Color.faint)
            }.padding(.bottom, 11)
            HStack(spacing: 9) {
                ForEach(Format.allCases) { format in
                    FormatButton(format: format, selected: format == studio.format) { studio.format = format }
                }
            }
            .padding(.bottom, 20)
            VStack(spacing: 0) {
                DeviceRow(symbol: "video", title: "Camera", options: studio.cameras,
                          selected: $studio.sources.cameraID, refresh: studio.refreshDevices)
                HStack(spacing: 0) {
                    Toggle("Remove background", isOn: $studio.sources.cutout)
                    Spacer(minLength: 24)
                    Toggle("Mirror", isOn: $studio.sources.mirror)
                }
                .font(.system(size: 12))
                .toggleStyle(.switch).controlSize(.small)
                .disabled(!studio.sources.cameraOn)
                .padding(.leading, 28).padding(.bottom, 13)
                Divider()
                DeviceRow(symbol: "mic", title: "Microphone", options: studio.mics,
                          selected: $studio.sources.micID, refresh: studio.refreshDevices)
                Divider()
                HStack(spacing: 10) {
                    Image(systemName: "cursorarrow").frame(width: 18).foregroundStyle(Color.faint)
                    Text("Show pointer").fontWeight(.medium)
                    Spacer()
                    Toggle("Show pointer", isOn: $studio.sources.pointer).labelsHidden().toggleStyle(.switch)
                        .controlSize(.small)
                }.frame(height: 42)
            }
            .padding(.horizontal, 15)
            .background(Color.field, in: RoundedRectangle(cornerRadius: 13))
            .overlay { RoundedRectangle(cornerRadius: 13).stroke(.white.opacity(0.065)) }
            .padding(.bottom, 14)
            HStack(spacing: 6) {
                Text("Save to").foregroundStyle(Color.faint)
                Button { studio.chooseFolder() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "folder")
                        Text(studio.folder.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .medium))
                    }
                }.buttonStyle(.plain).help(studio.folder.path)
                Spacer()
                Text("MP4").foregroundStyle(Color.faint)
            }.font(.system(size: 12)).padding(.horizontal, 3)
            Spacer(minLength: 16)
            HStack(spacing: 10) {
                if studio.previous != nil {
                    Button { studio.select(reuse: true) } label: {
                        Label("Reuse area", systemImage: "arrow.counterclockwise")
                            .frame(width: 132, height: 45).background(Color.field, in: RoundedRectangle(cornerRadius: 12))
                    }.buttonStyle(PressStyle())
                }
                Button { studio.select() } label: {
                    Label(studio.stage == .access ? "Checking access…" : "Select area", systemImage: "viewfinder")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.graphite).frame(maxWidth: .infinity).frame(height: 45)
                        .background(Color.mintFrame, in: RoundedRectangle(cornerRadius: 12))
                }.buttonStyle(PressStyle()).keyboardShortcut(.defaultAction)
            }
            Text("Drag a frame, then preview before recording.")
                .font(.system(size: 12)).foregroundStyle(Color.faint)
                .frame(maxWidth: .infinity).padding(.top, 10)
        }
        .padding(.horizontal, 26).padding(.top, 40).padding(.bottom, 21)
        .frame(width: 456, height: 544)
        .background(Color.graphite.overlay(
            RadialGradient(colors: [Color.mintFrame.opacity(0.055), .clear],
                           center: .topLeading, startRadius: 0, endRadius: 320)))
        .foregroundStyle(.white)
        .tint(.mintFrame)
        .disabled(studio.stage != .setup)
        .preferredColorScheme(.dark)
        .ignoresSafeArea()
    }
}

private struct DragArea: NSViewRepresentable {
    final class Handle: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }
    func makeNSView(context: Context) -> NSView { Handle() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct Controls: View {
    static let size = CGSize(width: 246, height: 214)
    @ObservedObject var studio: Studio

    private var ready: Bool { studio.stage == .preview || studio.stage == .recording }
    private var label: String {
        switch studio.stage {
        case .preparing: "Checking inputs…"
        case .countdown: "Cancel   ·   \(studio.countdown)"
        case .starting: "Starting…"
        case .recording: "Stop   \(String(format: "%02d:%02d", studio.elapsed / 60, studio.elapsed % 60))"
        case .saving: "Saving…"
        default: "Record"
        }
    }
    private var cameraSize: Binding<CGFloat> {
        Binding(get: { studio.box?.fraction ?? 0.5 }, set: { value in
            if var box = studio.box {
                box.resize(fraction: value)
                studio.place(box)
            }
        })
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "circle.grid.2x3.fill").font(.system(size: 12)).foregroundStyle(Color.faint)
                    Text(studio.stage == .recording ? "Live" : studio.format.rawValue)
                        .fontWeight(.bold).foregroundStyle(studio.stage == .recording ? Color.coral : Color.mintFrame)
                    Text(studio.area?.output.dimensions ?? "").foregroundStyle(Color.faint).font(.system(size: 12))
                    Spacer()
                }.frame(height: 20).overlay { DragArea() }
                if studio.stage == .preparing || studio.stage == .preview || studio.stage == .starting {
                    Button { studio.finish() } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(Color.faint)
                    }.buttonStyle(.plain).help("Back to setup")
                }
            }
            if let box = studio.box {
                HStack {
                    Button { studio.setEditing(!studio.editing) } label: {
                        Label(studio.editing ? "Lock camera" : "Move & resize",
                              systemImage: studio.editing ? "lock" : "arrow.up.and.down.and.arrow.left.and.right")
                            .frame(maxWidth: .infinity).frame(height: 27)
                            .background(Color.field, in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(PressStyle())
                    Slider(value: cameraSize, in: (box.minimum / box.limit)...1)
                        .controlSize(.small).frame(width: 78).accessibilityLabel("Camera size")
                }.disabled(!ready)
                Text(studio.editing ? "Drag the camera or a corner." : "Clicks pass through the camera.")
                    .font(.system(size: 11)).foregroundStyle(Color.faint)
            } else {
                Label("Camera off", systemImage: "video.slash").frame(height: 48)
            }
            HStack(spacing: 6) {
                Image(systemName: studio.sources.micOn ? "mic.fill" : "mic.slash")
                    .font(.system(size: 11)).foregroundStyle(Color.faint)
                if studio.sources.micOn {
                    HStack(spacing: 3) {
                        ForEach(0..<23, id: \.self) { i in
                            Capsule().fill(Double(i) / 23 < studio.level ? (i < 20 ? Color.mintFrame : Color.orange)
                                                   : Color.white.opacity(0.15))
                        }
                    }.frame(height: 7)
                } else {
                    Text("Microphone off").font(.system(size: 11)).foregroundStyle(Color.faint)
                    Spacer()
                }
            }.frame(height: 15)
            Spacer(minLength: 0)
            Button {
                switch studio.stage {
                case .preview: studio.record()
                case .countdown: studio.cancelCountdown()
                case .recording: studio.finish()
                default: break
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: studio.stage == .recording ? "stop.fill" : "record.circle")
                    Text(label).fontWeight(.semibold).monospacedDigit()
                }
                .font(.system(size: 14)).foregroundStyle(Color.graphite)
                .frame(maxWidth: .infinity).frame(height: 41)
                .background(Color.coral.opacity(ready || studio.stage == .countdown ? 1 : 0.55),
                            in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(PressStyle()).disabled(!ready && studio.stage != .countdown)
        }
        .padding(16)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color.graphite, in: RoundedRectangle(cornerRadius: 17))
        .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(0.15)) }
        .foregroundStyle(.white).font(.system(size: 12, weight: .medium))
        .tint(.mintFrame).preferredColorScheme(.dark)
    }
}
