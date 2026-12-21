import Cocoa
import AVFoundation

struct TaskRow: Codable, Equatable {
    let number: Int
    let state: String
    let start: Double
    let end: Double?
    var elapsed: String {
        let n = max(0, Int((end ?? Date().timeIntervalSince1970) - start))
        return String(format: "%02d:%02d", n / 60, n % 60)
    }
}

let colors: [String:NSColor] = ["working":.systemRed,"waiting":.systemYellow,"done":.systemGreen,"idle":.gray]
let titles = ["working":"正在工作","waiting":"等待确认","done":"任务已完成","idle":"空闲","error":"监控已断开"]
let defaults = UserDefaults.standard
let voicesDirectory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/CodexIsland/Voices")
let hasC = ["waiting","done"].allSatisfy { FileManager.default.isReadableFile(atPath:voicesDirectory.appendingPathComponent("C-" + $0 + ".mp3").path) }
let initialSettings: [String:Any] = ["mode":"自动","audio":"女声","rate":hasC ? "C" : "168","volume":0.7]

final class Island: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let speaker = AVSpeechSynthesizer()
    func silence() {
        sound?.stop()
        speaker.stopSpeaking(at:.immediate)
    }
    let lamp = TrafficLightView(frame:NSRect(x:0,y:0,width:scaledWidth,height:scaledHeight))
    let desk = NSPanel(contentRect:NSRect(x:0,y:0,width:scaledWidth,height:scaledHeight),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    var clearDesktop = false
    var clearSamples = 0
    var showLamp: Bool { mode == "桌面" || (mode == "自动" && clearDesktop) }

    func checkDesktop() {
        guard mode == "自动", let display = screen ?? NSScreen.main,
              let primary = NSScreen.screens.first else { return }
        var area = display.visibleFrame
        area.origin.y = primary.frame.maxY - area.maxY
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]]
        let busy = windows?.contains { w in
            guard w[kCGWindowLayer as String] as? Int == 0,
                  w[kCGWindowOwnerPID as String] as? Int != Int(getpid()),
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let rect = w[kCGWindowBounds as String] as? [String:Any],
                  let frame = CGRect(dictionaryRepresentation:rect as CFDictionary) else { return false }
            let visible = area.intersection(frame)
            return visible.width >= 80 && visible.height >= 48
        } ?? true
        clearSamples = busy ? 0 : min(2,clearSamples+1)
        let clear = clearSamples == 2
        if clear != clearDesktop {
            clearDesktop = clear
            hover = false
            render()
        }
    }

    func placeLamp() {
        guard let area = (screen ?? NSScreen.main)?.visibleFrame else { return }
        if !desk.setFrameUsingName("IslandLamp") || !area.contains(desk.frame) {
            desk.setFrameOrigin(NSPoint(x:area.maxX-scaledWidth-12,y:area.midY-scaledHeight/2))
        }
    }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let panel = NSPanel(contentRect:.zero, styleMask:[.borderless,.nonactivatingPanel], backing:.buffered, defer:false)
    let label = NSTextField(labelWithString:"")
    let dot = NSView()
    let worker = Process()
    var rows = [TaskRow]()
    var state = "idle"
    var peek = false
    var hover = false
    var sound: NSSound?
    var dismiss: Timer?
    var stop: Timer?
    var pending: Timer?
    var initialized = false
    var mode: String { defaults.string(forKey:"mode")! }
    var screen: NSScreen? { NSScreen.screens.first { $0.safeAreaInsets.top > 0 } }

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults:initialSettings)
        desk.contentView = lamp
        desk.isOpaque = false
        desk.backgroundColor = .clear
        desk.level = .floating
        desk.hidesOnDeactivate = false
        desk.collectionBehavior = [.canJoinAllSpaces,.ignoresCycle]
        lamp.ownerWindow = desk
        lamp.onClose = { [weak self] in defaults.set("岛",forKey:"mode"); self?.render() }
        lamp.onMuteToggle = { [weak self] in
            let audio = defaults.string(forKey:"audio") ?? "女声"
            if audio != "静音" { defaults.set(audio,forKey:"beforeMute") }
            defaults.set(audio == "静音" ? (defaults.string(forKey:"beforeMute") ?? "女声") : "静音",forKey:"audio")
            self?.silence()
            self?.render()
        }
        placeLamp()
        let sampling = Timer.scheduledTimer(withTimeInterval:0.45,repeats:true) { [weak self] _ in self?.checkDesktop() }
        sampling.tolerance = 0.08
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        let v = panel.contentView!
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.black.cgColor
        v.layer?.cornerRadius = 14
        dot.wantsLayer = true
        v.addSubview(dot)
        label.textColor = .white
        label.font = .monospacedDigitSystemFont(ofSize:13, weight:.medium)
        label.maximumNumberOfLines = 0
        v.addSubview(label)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        render()
        Timer.scheduledTimer(withTimeInterval:0.25,repeats:true) { [weak self] _ in
            guard let s = self, !s.showLamp, s.mode != "菜单栏", let display = s.screen else { return }
            let f = display.frame
            let hit = NSRect(x:f.midX-80,y:f.maxY-display.safeAreaInsets.top,width:160,height:display.safeAreaInsets.top)
            let on = hit.contains(NSEvent.mouseLocation) || (s.panel.isVisible && s.panel.frame.contains(NSEvent.mouseLocation))
            if on != s.hover { s.hover = on; s.render() }
        }
        Timer.scheduledTimer(withTimeInterval:1,repeats:true) { [weak self] _ in
            if self?.hover == true { self?.render() }
        }
        let pipe = Pipe()
        worker.standardOutput = pipe
        worker.executableURL = URL(fileURLWithPath:"/usr/bin/python3")
        worker.arguments = ["-IB",Bundle.main.url(forResource:"island",withExtension:"py")!.path]
        do { try worker.run() } catch { state = "error"; render(); return }
        DispatchQueue.global().async {
            var buffer = Data()
            let handle = pipe.fileHandleForReading
            while true {
                let data = handle.availableData
                if data.isEmpty { break }
                buffer.append(data)
                while let i = buffer.firstIndex(of:10) {
                    if let next = try? JSONDecoder().decode([TaskRow].self,from:buffer[..<i]) {
                        DispatchQueue.main.async { self.receive(next) }
                    }
                    buffer.removeSubrange(...i)
                }
            }
            DispatchQueue.main.async { self.transition("error", alert:false) }
        }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) { hover = false; placeLamp(); render() }
    func applicationWillTerminate(_ notification: Notification) { if worker.isRunning { worker.terminate() } }

    func receive(_ next:[TaskRow]) {
        let fresh = next.filter { !rows.contains($0) }
        rows = next
        let current = next.first?.state ?? "idle"
        let alert = initialized && fresh.contains {
            $0.state == current && (current == "waiting" ||
                (current == "done" && abs(Date().timeIntervalSince1970 - ($0.end ?? 0)) < 12))
        }
        initialized = true
        if current == "done" && !alert {
            if state != "done" && state != "idle" { transition("idle",alert:false) }
        } else if current != state || alert { transition(current,alert:alert) }
        else { render() }
    }

    func transition(_ next:String, alert:Bool) {
        dismiss?.invalidate()
        pending?.invalidate()
        silence()
        state = next
        peek = false
        render()
        guard alert else { return }
        pending = Timer.scheduledTimer(withTimeInterval:0.65,repeats:false) { _ in
            self.peek = true
            self.render()
            self.play(next)
            self.dismiss = Timer.scheduledTimer(withTimeInterval:next == "done" ? 5 : 3,repeats:false) { _ in
                self.peek = false
                if next == "done" { self.state = "idle" }
                self.render()
            }
        }
    }

    func play(_ key:String) {
        silence()
        stop?.invalidate()
        switch defaults.string(forKey:"audio") {
        case "静音": return
        case "音乐":
            let mp3 = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/traffic-light-sounds/done.mp3")
            sound = key == "done" ? NSSound(contentsOf:mp3,byReference:true) ?? NSSound(named:"Glass") : NSSound(named:"Basso")
        default:
            let voice = defaults.string(forKey:"rate")!
            sound = voice == "C" && hasC ? NSSound(contentsOf:voicesDirectory.appendingPathComponent("C-"+key+".mp3"),byReference:true) : nil
            if sound == nil {
                let line = AVSpeechUtterance(string:key == "done" ? "老大，任務已完成，Over！" : "老大，等待你確認，Over！")
                line.voice = AVSpeechSynthesisVoice(language:"zh-TW")
                line.rate = voice == "190" ? 0.55 : 0.48
                line.volume = defaults.float(forKey:"volume")
                speaker.speak(line)
                return
            }
        }
        sound?.volume = defaults.float(forKey:"volume")
        sound?.play()
        stop = Timer.scheduledTimer(withTimeInterval:10,repeats:false) { _ in self.sound?.stop() }
    }

    func render() {
        let color = colors[state] ?? .systemOrange
        item.button?.attributedTitle = NSAttributedString(string:"●",attributes:[.foregroundColor:color])
        item.button?.toolTip = titles[state]
        if showLamp {
            panel.orderOut(nil)
            lamp.state = state == "error" ? "idle" : state
            lamp.isMuted = defaults.string(forKey:"audio") == "静音"
            lamp.needsDisplay = true
            if !desk.isVisible { desk.orderFrontRegardless() }
            return
        }
        desk.orderOut(nil)
        guard let display = screen,
              mode != "菜单栏" && (hover || state != "idle") else { panel.orderOut(nil); return }
        panel.ignoresMouseEvents = true
        let v = panel.contentView!.layer!
        v.maskedCorners = [.layerMinXMinYCorner,.layerMaxXMinYCorner]
        let top = display.safeAreaInsets.top
        let gap = (display.auxiliaryTopRightArea?.minX ?? display.frame.midX+90) - display.frame.midX
        let expanded = (hover || peek)
        let list = rows.prefix(5).map { "任务 \($0.number)     \(titles[$0.state]!)     \($0.elapsed)" }
        let width: CGFloat = max(2*gap+48,expanded ? 310 : 0)
        let extra: CGFloat = expanded ? (hover ? CGFloat(max(1,list.count))*22+18 : 44) : 0
        let height: CGFloat = top + extra
        let origin = NSPoint(x:display.frame.midX-width/2,y:display.frame.maxY-height)
        let target = NSRect(origin:origin,size:NSSize(width:width,height:height))
        if panel.frame != target { panel.setFrame(target,display:true,animate:panel.isVisible) }
        dot.frame = NSRect(x:width-18,y:height-top/2-5,width:10,height:10)
        dot.layer?.cornerRadius = 5
        dot.layer?.backgroundColor = color.cgColor
        if ["working","waiting"].contains(state) {
            if dot.layer?.animation(forKey:"pulse") == nil {
                let a = CABasicAnimation(keyPath:"opacity")
                a.fromValue = 1; a.toValue = 0.42; a.duration = 1.1
                a.autoreverses = true; a.repeatCount = .infinity
                dot.layer?.add(a,forKey:"pulse")
            }
        } else { dot.layer?.removeAllAnimations() }
        label.isHidden = !expanded
        label.stringValue = hover && !list.isEmpty ? list.joined(separator:"\n") :
            titles[state]! + (state == "done" ? "   " + (rows.first?.elapsed ?? "") : "")
        label.alignment = .center
        label.frame = NSRect(x:0,y:10,width:width,height:max(0,extra-15))
        panel.orderFrontRegardless()
    }

    func menuNeedsUpdate(_ menu:NSMenu) {
        menu.removeAllItems()
        menu.addItem(withTitle:titles[state]!,action:nil,keyEquivalent:"")
        for row in rows.prefix(10) {
            menu.addItem(withTitle:"任务 \(row.number)   \(titles[row.state]!)   \(row.elapsed)",action:nil,keyEquivalent:"")
        }
        let voices = hasC ? ["C","168","190"] : ["168","190"]
        for (key,options) in [("mode",["自动","岛","菜单栏","桌面"]),("audio",["女声","音乐","静音"]),("rate",voices),("test",["waiting","done"])] {
            menu.addItem(.separator())
            for value in options {
                let title = ["岛":"灵动岛","女声":"台湾女声","C":"C · 俏皮女声","168":"系统女声 · 自然","190":"系统女声 · 轻快","waiting":"试听等待确认","done":"试听完成"][value] ?? value
                let entry = menu.addItem(withTitle:title,action:#selector(selectOption(_:)),keyEquivalent:"")
                entry.target = self
                entry.representedObject = [key,value]
                entry.state = defaults.string(forKey:key) == value ? .on : .off
            }
        }
        let volume = NSMenuItem()
        volume.view = NSSlider(value:defaults.double(forKey:"volume"),minValue:0,maxValue:1,target:self,action:#selector(adjust(_:)))
        volume.view?.frame = NSRect(x:0,y:0,width:180,height:26)
        menu.addItem(volume)
        menu.addItem(withTitle:"退出",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
    }
    @objc func adjust(_ slider:NSSlider) { defaults.set(slider.doubleValue,forKey:"volume"); sound?.volume = slider.floatValue }
    @objc func selectOption(_ entry:NSMenuItem) {
        guard let pair = entry.representedObject as? [String] else { return }
        if pair[0] == "test" { play(pair[1]); return }
        defaults.set(pair[1],forKey:pair[0])
        silence()
        hover = false
        render()
    }
}
