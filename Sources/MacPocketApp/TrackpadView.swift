import AppKit
import MacPocketCore
import SwiftUI

/// Tools → Trackpad: actions for multi-finger taps. Pointer speed and acceleration stay in System Settings:
/// trackpad services refuse those properties without an Apple entitlement.
struct TrackpadView: View {
    @ObservedObject private var service = TrackpadGestureService.shared
    @ObservedObject private var devices = PointerDeviceMonitor.shared
    @ObservedObject private var runtime = PocketModuleRuntime.shared
    @State private var interest = PointerDeviceInterest()
    @State private var trusted = AXIsProcessTrusted()
    private static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension")

    var body: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.l) {
            PocketPageHeading(title: "Trackpad", subtitle: "Üç ve dört parmakla dokunmaya eylem ata; orta tıklama kazan.",
                              icon: "rectangle.and.hand.point.up.left") {
                EmptyView()
            } summary: {
                if !trusted {
                    PocketPermissionCard.accessibility(granted: false, detail: "Dokunmaları eyleme çevirmek için.")
                }
                deviceStatus
            }
            ScrollView {
                VStack(alignment: .leading, spacing: PocketSpacing.l) {
                    if !runtime.available.contains(.trackpad) {
                        PocketModuleOffCard(module: .trackpad)
                    } else {
                        gestures
                    }
                    pointerNote
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .pocketPage()
        .onAppear {
            interest.begin()
            service.refreshEnvironment()
        }
        .onDisappear { interest.end() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            trusted = AXIsProcessTrusted()
            service.refreshEnvironment()
        }
    }

    @ViewBuilder private var deviceStatus: some View {
        if devices.trackpads.isEmpty {
            PocketMessage("Trackpad bulunamadı. Ayarların kaydedilir ve bir trackpad bağlanınca uygulanır.", tone: .neutral)
        } else {
            VStack(alignment: .leading, spacing: PocketSpacing.s) {
                ForEach(devices.trackpads) { trackpad in
                    HStack(spacing: PocketSpacing.s) {
                        Image(systemName: "rectangle.and.hand.point.up.left").foregroundStyle(.secondary).accessibilityHidden(true)
                        Text(verbatim: trackpad.name)
                        Spacer(minLength: PocketSpacing.m)
                        PocketStatusBadge(text: "Bağlı", systemImage: "checkmark.circle", tone: .success)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pocketCard(padding: PocketSpacing.m)
        }
    }

    @ViewBuilder private var gestures: some View {
        PocketFeatureSwitchCard(title: "Dokunma eylemlerini kullan",
                                detail: "Parmaklar kaymadan dokunup kalkınca eylem çalışır. Kaydırma, tıklama ve Pencere Geçişi hareketleri etkilenmez.",
                                isOn: $service.settings.enabled)
        if !service.isAvailable {
            PocketMessage("Bu Mac’te dokunma algılama kullanılamıyor; trackpad dokunuşları okunamadı.", tone: .warning)
        }
        VStack(alignment: .leading, spacing: PocketSpacing.m) {
            PocketSectionHeader("Hareketler", icon: "hand.tap")
            ForEach(TrackpadTapGesture.allCases) { gesture in
                gestureRow(gesture)
                if gesture != TrackpadTapGesture.allCases.last { Divider() }
            }
            Text("Orta tıklama, Dock Önizlemeleri’nde pencereyi kapatır ve tarayıcılarda bağlantıyı yeni sekmede açar.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
        .disabled(!service.settings.enabled)
    }

    @ViewBuilder private func gestureRow(_ gesture: TrackpadTapGesture) -> some View {
        let binding = service.settings.binding(for: gesture)
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            // The same columns as the Fare → Tuşlar rows.
            HStack {
                Text(gesture.localizedTitle).frame(width: 150, alignment: .leading)
                InputActionPicker(label: Text("\(gesture.localizedTitle) eylemi"), selection: Binding(get: { binding.action }, set: { action in
                    service.settings.set(.init(action ?? .native, shortcut: service.settings.binding(for: gesture).shortcut), for: gesture)
                }))
                .accessibilityLabel(Text("\(gesture.localizedTitle) eylemi"))
                Spacer(minLength: 0)
            }
            if binding.action == .shortcut {
                KeyComboRecorder(combo: Binding(get: { service.settings.binding(for: gesture).shortcut }, set: {
                    service.settings.set(.init(.shortcut, shortcut: $0), for: gesture)
                }), allowsClearing: true, requiresModifier: false)
                .accessibilityLabel(Text("\(gesture.localizedTitle) kısayolu"))
                if !binding.isExecutable {
                    Text("Kısayol kaydedilene kadar bu hareket bir şey yapmaz.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if binding.isExecutable, !service.actionAvailable(binding.action) {
                Label("Bu eylem şu anda kapalı. İlgili aracı veya modülü etkinleştir.", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if service.conflicts.contains(gesture) {
                HStack(spacing: PocketSpacing.s) {
                    Label("Sistemin üç parmakla dokunma ayarı da açık; ikisi birlikte tetiklenir.", systemImage: "info.circle")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Sistem Ayarları…") { if let url = Self.settingsURL { NSWorkspace.shared.open(url) } }
                        .buttonStyle(.borderless).font(.caption)
                }
            }
        }
    }

    private var pointerNote: some View {
        VStack(alignment: .leading, spacing: PocketSpacing.s) {
            PocketSectionHeader("İmleç", icon: "cursorarrow.motionlines")
            Text("Trackpad’in imleç hızı ve ivmesi yalnız Sistem Ayarları’ndan değişir; macOS bu ayarları başka uygulamalara açmıyor.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Sistem Ayarları…") { if let url = Self.settingsURL { NSWorkspace.shared.open(url) } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .pocketCard()
    }
}
