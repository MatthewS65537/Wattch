from pathlib import Path

d = Path("App/Dashboard.swift")
d.write_text(d.read_text().replace("private var healthPage = false", 'private var healthPage = UserDefaults.standard.bool(forKey: "showHealth")')
             .replace("contrast == .increased", 'contrast == .increased || UserDefaults.standard.bool(forKey: "fixtureContrast")')
             .replace("var controller: EnergyCounter?", '''if UserDefaults.standard.bool(forKey: "preview") {
                    display = DisplayReading(label: "Display backlight", value: "6.4 W")
                    return
                }
                var controller: EnergyCounter?'''))
p = Path("App/Activity.swift")
p.write_text(p.read_text().replace("if let recent = Self.recent", '''if UserDefaults.standard.bool(forKey: "preview") {
                status = "CPU estimate"
                signals = "GPU 0.1 W"
                rates = [AppRate(id: 1, name: "Safari", icon: NSWorkspace.shared.icon(forFile: "/Applications/Safari.app"), value: "0.4%/h", helpers: 4),
                         AppRate(id: 2, name: "Preview", icon: NSWorkspace.shared.icon(forFile: "/System/Applications/Preview.app"), value: "0.2%/h", helpers: 1),
                         AppRate(id: 3, name: "Notes", icon: NSWorkspace.shared.icon(forFile: "/System/Applications/Notes.app"), value: "<0.1%/h", helpers: 2)]
                return
            }
            if let recent = Self.recent'''))
