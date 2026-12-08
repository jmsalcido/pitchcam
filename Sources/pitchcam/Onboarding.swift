import AppKit
import AVFoundation
import ServiceManagement
import SwiftUI

/// First-run welcome window: walks through Screen Recording, Camera and
/// Microphone access, and restarts PitchCam so Screen Recording takes effect.
@MainActor
final class OnboardingWindow: NSObject, NSWindowDelegate {
    static let shared = OnboardingWindow()

    private var window: NSWindow?
    private let model = SetupModel()

    func show(_ page: SetupPage = .welcome) {
        model.page = page
        model.startPolling()
        let w = window ?? makeWindow()
        window = w
        if !w.isVisible { w.center() }
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        model.onFinish = { [weak self] in self?.window?.close() }
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 580, height: 620),
                         styleMask: [.titled, .closable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Welcome to PitchCam"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.contentView = NSHostingView(rootView: OnboardingView(m: model))
        return w
    }

    func windowWillClose(_ notification: Notification) {
        model.stopPolling()
        Prefs.onboarded = true  // dismissed: don't pop up again; the menu has "Finish Setup…"
    }
}

/// Quits and reopens PitchCam (Screen Recording only applies to a fresh process).
@MainActor
enum AppRelaunch {
    static func now() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 0.8; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? p.run()
        NSApp.terminate(nil)
    }
}

enum SetupPage: Int { case welcome, permissions, done }

enum Access { case granted, notAsked, denied, needsRestart }

enum PrivacyPane: String {
    case screen = "Privacy_ScreenCapture", camera = "Privacy_Camera", mic = "Privacy_Microphone"
    func open() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(rawValue)")!)
    }
}

/// Page and live permission state behind the onboarding views.
@MainActor
final class SetupModel: ObservableObject {
    @Published var page: SetupPage = .welcome
    @Published private(set) var screen: Access = .notAsked
    @Published private(set) var camera: Access = .notAsked
    @Published private(set) var mic: Access = .notAsked
    @Published private(set) var openAtLogin = SMAppService.mainApp.status == .enabled
    var onFinish: () -> Void = {}
    private var timer: Timer?

    var allGranted: Bool { screen == .granted && camera == .granted && mic == .granted }

    /// True when something the current menu choices rely on is still off.
    static var needsSetup: Bool {
        if !CGPreflightScreenCaptureAccess() { return true }
        if Prefs.camera() != nil, av(.video) != .granted { return true }
        if Prefs.microphone() != nil, av(.audio) != .granted { return true }
        return false
    }

    private static func av(_ type: AVMediaType) -> Access {
        switch AVCaptureDevice.authorizationStatus(for: type) {
        case .authorized: return .granted
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    func refresh() {
        // Preflight stays false until restart, so after asking we can only say "restart".
        screen = CGPreflightScreenCaptureAccess() ? .granted : (Prefs.screenRequested ? .needsRestart : .notAsked)
        camera = Self.av(.video)
        mic = Self.av(.audio)
        openAtLogin = SMAppService.mainApp.status == .enabled
    }

    func startPolling() {
        refresh()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    func go(_ p: SetupPage) {
        withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { page = p }
    }

    func requestScreen() {
        Prefs.screenRequested = true
        CGRequestScreenCaptureAccess()
        withAnimation { refresh() }
    }

    func request(_ type: AVMediaType) {
        Task {
            _ = await Permissions.ensure(type)
            NSApp.activate()
            withAnimation { refresh() }
        }
    }

    func restart() {
        Prefs.resumeOnboarding = true
        AppRelaunch.now()
    }

    func setOpenAtLogin(_ on: Bool) {
        if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
        refresh()
    }

    func finish() {
        Prefs.onboarded = true
        onFinish()
    }
}

// MARK: - Views

private let brandBlue = Color(red: 0x4f / 255, green: 0x86 / 255, blue: 1)
private let brandSky = Color(red: 0x7a / 255, green: 0xa5 / 255, blue: 1)
private let brandRed = Color(red: 1, green: 0x3b / 255, blue: 0x30 / 255)

struct OnboardingView: View {
    @ObservedObject var m: SetupModel

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch m.page {
                case .welcome: WelcomePage(m: m).transition(slide)
                case .permissions: PermissionsPage(m: m).transition(slide)
                case .done: DonePage(m: m).transition(slide)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 8) {
                ForEach(0..<3) { i in
                    Capsule()
                        .fill(i == m.page.rawValue ? brandBlue : Color.secondary.opacity(0.3))
                        .frame(width: i == m.page.rawValue ? 20 : 7, height: 7)
                }
            }
            .animation(.spring(response: 0.4), value: m.page)
            .padding(.bottom, 22)
            .accessibilityHidden(true)
        }
        .frame(width: 580, height: 620)
        .background(Backdrop().ignoresSafeArea())
    }

    private var slide: AnyTransition {
        .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .move(edge: .leading).combined(with: .opacity))
    }
}

private struct WelcomePage: View {
    @ObservedObject var m: SetupModel
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 36)
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 148, height: 148)
                .shadow(color: brandBlue.opacity(0.35), radius: 24, y: 10)
                .scaleEffect(appeared ? 1 : 0.6)
                .opacity(appeared ? 1 : 0)
                .accessibilityLabel("PitchCam logo")

            Text("Welcome to PitchCam")
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .padding(.top, 18)
            Text("Record your screen with your face in a bubble,\nyour voice and your clicks — in one click.")
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 8)

            HStack(spacing: 12) {
                Feature(symbol: "rectangle.dashed", title: "Screen, window\nor area")
                Feature(symbol: "person.crop.circle.fill", title: "Round face\nbubble")
                Feature(symbol: "waveform", title: "Mic and\ncomputer sound")
                Feature(symbol: "cursorarrow.click.2", title: "Click\nripples")
            }
            .padding(.top, 28)
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 12)

            Spacer()
            Button("Get Started") { m.go(.permissions) }
                .buttonStyle(PrimaryButton())
                .keyboardShortcut(.defaultAction)
            Text("Takes about a minute.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.top, 10)
                .padding(.bottom, 18)
        }
        .padding(.horizontal, 40)
        .onAppear {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.7).delay(0.05)) { appeared = true }
        }
    }
}

private struct Feature: View {
    let symbol: String
    let title: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(brandBlue)
                .frame(height: 26)
            Text(title)
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(Card())
    }
}

private struct PermissionsPage: View {
    @ObservedObject var m: SetupModel

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 40)
            Text("Let PitchCam see and hear")
                .font(.system(size: 26, weight: .bold, design: .rounded))
            Text("macOS asks you to approve each of these once.\nYou can change them anytime in System Settings.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 6)

            VStack(spacing: 12) {
                PermissionCard(symbol: "rectangle.inset.filled.and.person.filled", tint: brandRed,
                               title: "Screen Recording", reason: "So PitchCam can record what’s on your screen.",
                               access: m.screen, allow: m.requestScreen, settings: PrivacyPane.screen.open) {
                    RestartSteps(m: m)
                }
                PermissionCard(symbol: "video.fill", tint: brandBlue,
                               title: "Camera", reason: "For the round bubble with your face.",
                               access: m.camera, allow: { m.request(.video) }, settings: PrivacyPane.camera.open) {
                    EmptyView()
                }
                PermissionCard(symbol: "mic.fill", tint: .orange,
                               title: "Microphone", reason: "So your voice is part of the recording.",
                               access: m.mic, allow: { m.request(.audio) }, settings: PrivacyPane.mic.open) {
                    EmptyView()
                }
            }
            .padding(.top, 24)
            .animation(.spring(response: 0.4, dampingFraction: 0.85), value: m.screen)

            Spacer()
            HStack {
                Button("Back") { m.go(.welcome) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                Spacer()
                if m.allGranted {
                    Button("Continue") { m.go(.done) }
                        .buttonStyle(PrimaryButton())
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Skip for Now") { m.go(.done) }
                        .buttonStyle(SecondaryButton())
                }
            }
            .padding(.bottom, 18)
        }
        .padding(.horizontal, 40)
    }
}

private struct PermissionCard<Extra: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    let reason: String
    let access: Access
    let allow: () -> Void
    let settings: () -> Void
    @ViewBuilder let extra: () -> Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint.gradient))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(reason).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                trailing
            }
            if access == .needsRestart { extra() }
        }
        .padding(14)
        .background(Card(highlight: access == .needsRestart ? .orange : nil))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var trailing: some View {
        switch access {
        case .granted:
            Label("Allowed", systemImage: "checkmark.circle.fill")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.green)
                .transition(.scale.combined(with: .opacity))
        case .notAsked:
            Button("Allow", action: allow).buttonStyle(PrimaryButton(compact: true))
        case .denied:
            Button("Open Settings", action: settings).buttonStyle(SecondaryButton(compact: true))
        case .needsRestart:
            Label("Almost there", systemImage: "clock.fill")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.orange)
        }
    }
}

/// Shown under Screen Recording once it was asked for but isn't active yet.
private struct RestartSteps: View {
    @ObservedObject var m: SetupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Step(n: 1, text: "In System Settings, turn on **PitchCam** under Screen & System Audio Recording.")
            Step(n: 2, text: "Restart PitchCam. macOS only applies this permission after a restart — PitchCam closes for a second and brings you right back here.")
            HStack(spacing: 10) {
                Button("Open System Settings", action: PrivacyPane.screen.open)
                    .buttonStyle(SecondaryButton(compact: true))
                Button("Restart PitchCam", action: m.restart)
                    .buttonStyle(PrimaryButton(compact: true))
            }
            .padding(.leading, 30)
        }
        .padding(.leading, 52)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

private struct Step: View {
    let n: Int
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(.orange))
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct DonePage: View {
    @ObservedObject var m: SetupModel
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 40)
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(.white, .green)
                .scaleEffect(appeared ? 1 : 0.4)
                .opacity(appeared ? 1 : 0)
            Text("You’re ready to record")
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .padding(.top, 14)
            Text("PitchCam lives in your menu bar, at the top of the screen.")
                .foregroundStyle(.secondary)
                .padding(.top, 6)

            MenuBarHint().padding(.top, 20)

            VStack(spacing: 10) {
                Shortcut(keys: "⌃⌥⌘R", text: "Record an area (press again to stop)")
                Shortcut(keys: "⌃⌥⌘S", text: "Record the whole screen")
                Shortcut(keys: "⌃⌥⌘P", text: "Pause or resume")
            }
            .padding(16)
            .background(Card())
            .padding(.top, 20)

            Toggle("Open PitchCam when I log in", isOn: Binding(get: { m.openAtLogin }, set: m.setOpenAtLogin))
                .toggleStyle(.switch)
                .padding(.top, 16)

            if !m.allGranted {
                Label("Some permissions are still off. Choose **Finish Setup…** in the menu anytime.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .padding(.top, 12)
            }

            Spacer()
            HStack {
                Button("Back") { m.go(.permissions) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") { m.finish() }
                    .buttonStyle(PrimaryButton())
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.bottom, 18)
        }
        .padding(.horizontal, 40)
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.6).delay(0.1)) { appeared = true }
        }
    }
}

/// A small drawing of the menu bar with PitchCam's icon pointed out.
private struct MenuBarHint: View {
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 14) {
            Spacer()
            Image(systemName: "wifi")
            Image(systemName: "battery.75percent")
            ZStack {
                Circle()
                    .stroke(brandRed, lineWidth: 2)
                    .frame(width: 30, height: 30)
                    .scaleEffect(pulse ? 1.25 : 0.9)
                    .opacity(pulse ? 0 : 0.9)
                Image(systemName: "record.circle").font(.system(size: 15, weight: .semibold))
            }
            .frame(width: 22)
            Text("Mon 9:41").font(.callout.monospacedDigit())
        }
        .foregroundStyle(.primary.opacity(0.8))
        .padding(.horizontal, 14)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.quaternary))
        .accessibilityLabel("PitchCam’s record icon is in the menu bar, near the clock")
        .onAppear {
            withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { pulse = true }
        }
    }
}

private struct Shortcut: View {
    let keys: String
    let text: String

    var body: some View {
        HStack {
            Text(keys)
                .font(.system(.callout, design: .rounded).weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.quaternary))
            Text(text).font(.callout)
            Spacer()
        }
    }
}

// MARK: - Styling

private struct Card: View {
    var highlight: Color? = nil

    var body: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(.background.opacity(0.6))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(highlight?.opacity(0.6) ?? Color.primary.opacity(0.08), lineWidth: 1)
            )
    }
}

private struct PrimaryButton: ButtonStyle {
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(compact ? .callout.weight(.semibold) : .headline)
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 14 : 28)
            .padding(.vertical, compact ? 6 : 11)
            .background(Capsule().fill(LinearGradient(colors: [brandSky, brandBlue], startPoint: .top, endPoint: .bottom)))
            .shadow(color: brandBlue.opacity(compact ? 0.2 : 0.35), radius: compact ? 4 : 10, y: 4)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

private struct SecondaryButton: ButtonStyle {
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(compact ? .callout.weight(.medium) : .headline.weight(.medium))
            .padding(.horizontal, compact ? 14 : 24)
            .padding(.vertical, compact ? 6 : 11)
            .background(Capsule().fill(.quaternary))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

/// Window background: system material with a faint brand glow.
private struct Backdrop: View {
    var body: some View {
        ZStack {
            Material()
            RadialGradient(colors: [brandBlue.opacity(0.18), .clear], center: .top, startRadius: 0, endRadius: 420)
        }
    }

    private struct Material: NSViewRepresentable {
        func makeNSView(context: Context) -> NSVisualEffectView {
            let v = NSVisualEffectView()
            v.material = .underWindowBackground
            v.blendingMode = .behindWindow
            v.state = .active
            return v
        }
        func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
    }
}
