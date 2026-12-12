import AppKit
import GhosttyKit
import LmuxTerminal
import LmuxTokens
import SwiftUI
@testable import LmuxUI

// `lmux-apptest --settings`: the Settings window (themes, font, notifications, general) and live config reload.

@MainActor
func configFloat(_ cfg: ghostty_config_t?, _ key: String) -> Double? {
    guard let cfg else { return nil }
    var v: Float = 0
    return ghostty_config_get(cfg, &v, key, UInt(key.lengthOfBytes(using: .utf8))) ? Double(v) : nil
}

@MainActor
func configBackground(_ cfg: ghostty_config_t?) -> String? {
    guard let cfg else { return nil }
    var c = ghostty_config_color_s()
    let key = "background"
    guard ghostty_config_get(cfg, &c, key, UInt(key.lengthOfBytes(using: .utf8))) else { return nil }
    return String(format: "#%02x%02x%02x", c.r, c.g, c.b)
}

func hexOf(_ c: NSColor) -> String {
    let s = c.usingColorSpace(.sRGB)!
    return String(format: "#%02x%02x%02x", Int(round(s.redComponent * 255)), Int(round(s.greenComponent * 255)), Int(round(s.blueComponent * 255)))
}

@MainActor
func runSettings() async -> Int32 {
    let r = Report()
    let c = makeController()
    let cfgURL = LmuxConfig.configFile
    r.section = "config"
    r.check("lmux's config is the temp file (LMUX_CONFIG_FILE), never ~/.config/lmux", cfgURL.path.hasPrefix(paths.stateDir.deletingLastPathComponent().path)
            || !cfgURL.path.hasPrefix(NSHomeDirectory() + "/.config"), cfgURL.path)
    try? FileManager.default.removeItem(at: cfgURL)
    c.openConfigFile()
    let header = (try? String(contentsOf: cfgURL, encoding: .utf8)) ?? ""
    r.check("Open config file creates it with a helpful commented header (never blank)",
            header.hasPrefix("# lmux config") && header.contains("theme = light:Nord Light,dark:Nord"), header)
    try? (header + "cursor-style = bar\n# my note\n").write(to: cfgURL, atomically: true, encoding: .utf8)
    c.openConfigFile()
    r.check("…and leaves an existing file alone", ((try? String(contentsOf: cfgURL, encoding: .utf8)) ?? "").contains("# my note"))

    // ------------------------------------------------------------------ themes
    r.section = "themes"
    let themesDir = URL(fileURLWithPath: env["GHOSTTY_RESOURCES_DIR"]!).appendingPathComponent("themes")
    var unresolved: [String] = []
    for name in LmuxThemes.all {
        guard FileManager.default.fileExists(atPath: themesDir.appendingPathComponent(name).path), let pal = ThemePalette.load(name),
              let cfg = LmuxConfig.load(fontProfile: .korean, overrides: ["theme = \(name)"]) else { unresolved.append(name); continue }
        if ghostty_config_diagnostics_count(cfg) != 0 || configBackground(cfg) != hexOf(pal.background) { unresolved.append(name) }
        ghostty_config_free(cfg)
    }
    r.check("all \(LmuxThemes.all.count) bundled themes resolve in libghostty (background = the theme file's)", unresolved.isEmpty && LmuxThemes.all.count >= 20,
            "\(unresolved)")
    let bundleBytes = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../Resources/themes").standardized, includingPropertiesForKeys: [.fileSizeKey]))?
        .reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) } ?? -1
    print("INFO  [themes] \(LmuxThemes.all.count + 0) themes, \(bundleBytes) bytes")
    r.check("the bundled themes are well under 1MB", bundleBytes > 0 && bundleBytes < 100_000, "\(bundleBytes)")
    r.check("every light/dark pair names bundled themes", LmuxThemes.pairs.allSatisfy { LmuxThemes.all.contains($0.light) && LmuxThemes.all.contains($0.dark) })

    // ------------------------------------------------------------------ Settings window
    r.section = "settings window"
    c.openSettings()
    let sw = c.settingsWindow
    let tabs = (sw?.contentViewController as? NSTabViewController)?.tabViewItems.map(\.label) ?? []
    r.check("⌘, builds the Settings window: Appearance, Font, Notifications, General", tabs == ["Appearance", "Font", "Notifications", "General"], "\(tabs)")
    r.check("…headless: never shown, never key", sw?.isVisible == false && sw?.isKeyWindow == false && !NSApp.isActive)
    r.check("Settings… in the app menu opens it (⌘,)", (NSApp.mainMenu?.items.first?.submenu?.items.first { $0.title == "Settings…" })?.action
            == #selector(LmuxController.openSettings))
    guard let m = c.settingsModel else { r.check("settings model", false); return finish(r, c) }
    r.check("first open: the current theme is selected (Nord Light / Nord)", m.lightTheme == "Nord Light" && m.darkTheme == "Nord")
    r.check("a theme given as a file path shows only its file name (#7)",
            SettingsModel.themeLabel("/Users/woo/.config/ghostty/themes/Concoctis-Dark-Soft") == "Concoctis-Dark-Soft"
            && SettingsModel.themeLabel("Nord") == "Nord"
            && SettingsModel.themeLabel(String(repeating: "x", count: 80)).count == 24)
    let reloads0 = c.configReloads
    m.galleryDark = true
    m.chooseTheme("Dracula")
    m.galleryDark = false
    m.chooseTheme("Catppuccin Latte")
    let text1 = (try? String(contentsOf: cfgURL, encoding: .utf8)) ?? ""
    r.check("clicking theme cards writes theme = light:Catppuccin Latte,dark:Dracula", text1.contains("theme = light:Catppuccin Latte,dark:Dracula")
            && text1.components(separatedBy: "\ntheme =").count == 2, text1)
    r.check("…keeping the other lines and comments", text1.contains("cursor-style = bar") && text1.contains("# my note") && text1.hasPrefix("# lmux config"))
    r.check("…and reloads every pane (2 reloads)", c.configReloads == reloads0 + 2)
    m.galleryDark = true; m.chooseTheme("Dracula"); m.galleryDark = false; m.chooseTheme("Dracula")
    r.check("the new theme is live: libghostty's background is Dracula's", c.runtime.background.map(hexOf) == "#282a36"
            && configBackground(c.runtime.config) == "#282a36", c.runtime.background.map(hexOf) ?? "nil")
    let p1 = c.model.selected!.panes[0]
    _ = await waitFor(2) { p1.surface.terminalBackground.map(hexOf) == "#282a36" }
    r.check("…the open pane follows (CONFIG_CHANGE), no restart", p1.surface.terminalBackground.map(hexOf) == "#282a36",
            p1.surface.terminalBackground.map(hexOf) ?? "nil")
    m.chooseTheme("Nord Light"); m.galleryDark = true; m.chooseTheme("Nord")

    r.section = "font"
    let fams = LmuxFonts.families()
    let notFixed = fams.filter { f in
        guard f != LmuxFonts.embedded, let font = NSFontManager.shared.font(withFamily: f, traits: [], weight: 5, size: 12) else { return false }
        return !font.isFixedPitch && !font.fontDescriptor.symbolicTraits.contains(.monoSpace)
            && !(NSFontManager.shared.availableMembers(ofFontFamily: f) ?? []).contains { (($0[3] as? NSNumber)?.uintValue ?? 0) & NSFontTraitMask.fixedPitchFontMask.rawValue != 0 }
    }
    r.check("the font list has only fixed-pitch families (\(fams.count)), plus D2Coding and JetBrains Mono",
            notFixed.isEmpty && fams.contains("D2Coding") && fams.contains("JetBrains Mono") && !fams.contains("Helvetica") && !fams.contains("Helvetica Neue"),
            "\(notFixed)")
    try? LmuxConfigFile().set("font-family", ["\"\"", "D2Coding", "Pravka Nerd Font Mono"])
    m.reload()
    r.check("the picker shows the chain: D2Coding + Pravka Nerd Font Mono", m.fontFamily == "D2Coding" && m.fallbacks == ["Pravka Nerd Font Mono"])
    let reloads1 = c.configReloads
    m.chooseFont("Menlo")
    r.check("choosing Menlo keeps the Nerd Font fallback", LmuxConfig.fontFamilyChain() == ["Menlo", "Pravka Nerd Font Mono"]
            && c.configReloads == reloads1 + 1, "\(LmuxConfig.fontFamilyChain())")
    m.addFallback("D2Coding")
    r.check("Add Fallback appends (D2Coding for Hangul)", LmuxConfig.fontFamilyChain() == ["Menlo", "Pravka Nerd Font Mono", "D2Coding"])
    m.removeFallback("Pravka Nerd Font Mono")
    r.check("…and − removes one", LmuxConfig.fontFamilyChain() == ["Menlo", "D2Coding"])
    r.check("the Hangul codepoint map stays (D2Coding for Hangul)", (LmuxConfig.load(fontProfile: .korean).map { _ in true } ?? false)
            && LmuxConfig.plan(fontProfile: .korean, userSets: { _ in true }).beforeUser.contains { $0.hasPrefix("font-codepoint-map = U+AC00-U+D7A3=D2Coding") })
    m.setFontSize(16)
    r.check("size 16 writes font-size = 16 and is live", ((try? String(contentsOf: cfgURL, encoding: .utf8)) ?? "").contains("font-size = 16")
            && configFloat(c.runtime.config, "font-size") == 16, "\(configFloat(c.runtime.config, "font-size") ?? -1)")
    r.check("the preview uses the font with its fallbacks as the cascade", m.previewFont(size: 13).fontDescriptor
        .object(forKey: .cascadeList).map { ($0 as? [NSFontDescriptor])?.count == 1 } ?? false)

    r.section = "settings"
    m.setAppearance(.dark)
    r.check("Appearance Dark sets the app's appearance", NSApp.appearance?.name == .darkAqua)
    m.setSidebarMatch(true)
    r.check("Sidebar matches the terminal background", c.root.sidebarBackdrop.matchColor != nil && c.root.sidebarBackdrop.material.isHidden)
    m.setSound("Glass"); m.setDockBadge(true); m.setUnreadRing(false); m.setWarnBeforeQuit(false)
    r.check("sound reaches the notifier", c.notifier.sound == "Glass")
    let relaunched = LmuxSettings(url: paths.stateDir.appendingPathComponent("settings.plist"))
    r.check("settings survive a relaunch (read back from the state dir)", relaunched.appearance == .dark && relaunched.sidebarMatchesTerminal
            && relaunched.notificationSound == "Glass" && relaunched.dockBadge && !relaunched.unreadRing && !relaunched.warnBeforeQuit)
    r.check("…as do theme and font (lmux's config)", LmuxThemes.current == "light:Nord Light,dark:Nord" && LmuxConfig.fontFamilyChain() == ["Menlo", "D2Coding"])
    r.check("Ask before quitting off: ⌘Q doesn't ask", c.shouldTerminate() == .terminateNow)
    m.setAppearance(.system)
    m.setSidebarMatch(false)
    m.setWarnBeforeQuit(true); m.setUnreadRing(true); m.setDockBadge(false); m.setSound("Off")
    r.check("Appearance System gives the system's back", NSApp.appearance == nil && c.root.sidebarBackdrop.matchColor == nil)

    c.setAppearance(.system)
    return finish(r, c)
}

/// `--settings-shots D`: each Settings tab, light and dark, offscreen.
@MainActor
func runSettingsShots(_ dir: URL) async -> Int32 {
    let c = makeController()
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try? LmuxConfigFile().set("font-family", ["\"\"", "D2Coding", "Pravka Nerd Font Mono"])
    c.openSettings()
    guard let m = c.settingsModel else { return 1 }
    func render<V: View>(_ view: V, _ name: String, dark: Bool) async {
        let v = NSHostingView(rootView: view)
        let holder = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 640, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        holder.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        holder.contentView = v
        v.layoutSubtreeIfNeeded()
        holder.setContentSize(v.fittingSize)
        v.layoutSubtreeIfNeeded()
        await sleepMs(500)
        v.layoutSubtreeIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        let url = dir.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print("wrote \(url.path)")
    }
    for dark in [false, true] {
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        m.galleryDark = dark
        for tab in SettingsTab.allCases {
            await render(SettingsShotFrame(tab: tab, model: m), "settings-\(tab.title.lowercased())", dark: dark)
        }
    }
    // #7: a theme given as a long file path must not push the window wider.
    NSApp.appearance = NSAppearance(named: .aqua)
    let (light0, dark0) = (m.lightTheme, m.darkTheme)
    m.lightTheme = "/Users/someone/.config/ghostty/themes/Concoctis-Dark-Soft"
    m.darkTheme = "/Users/someone/.config/ghostty/themes/A-Very-Long-Theme-Name-From-Somewhere"
    m.galleryDark = false
    await render(SettingsShotFrame(tab: .appearance, model: m), "settings-appearance-theme-path", dark: false)
    (m.lightTheme, m.darkTheme) = (light0, dark0)
    NSApp.appearance = nil
    c.shutdown()
    return 0
}

/// A tab as the window shows it: the toolbar row of tabs (drawn here: headless can't capture the
/// real toolbar) over the tab's content.
struct SettingsShotFrame: View {
    let tab: SettingsTab
    let model: SettingsModel
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(SettingsTab.allCases, id: \.self) { t in
                    VStack(spacing: 3) {
                        Image(systemName: t.symbol).font(.system(size: 17))
                        Text(t.title).font(.system(size: 11))
                    }
                    .foregroundStyle(t == tab ? Color.accentColor : Color.secondary)
                    .frame(width: 84, height: 50)
                    .background(RoundedRectangle(cornerRadius: 6).fill(t == tab ? Color.primary.opacity(0.07) : .clear))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(Color(nsColor: .windowBackgroundColor))
            Divider()
            SettingsTabView(tab: tab, model: model)
        }
        .frame(width: SettingsTabView.width)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
