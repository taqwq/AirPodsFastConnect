class Connector {
    __New() {
        this.config := A_ScriptDir "\config.ini"
        this.logDir := A_ScriptDir "\logs"
        DirCreate(this.logDir)
        this.bt := Bluetooth()
        this.audio := WindowsAudio()
        this.addressText := IniRead(this.config, "Device", "Address", "")
        this.address := RegExMatch(this.addressText, "i)^[0-9a-f]{12}$") ? Integer("0x" this.addressText) : 0
        this.endpoint := IniRead(this.config, "Device", "EndpointId", "")
        this.name := IniRead(this.config, "Device", "Name", "")
        this.diagnostic := IniRead(this.config, "Timing", "Diagnostic", "0") = "1"
        this.pollMs := Integer(IniRead(this.config, "Timing", "PollMs", "100"))
        this.outputPollMs := Integer(IniRead(this.config, "Timing", "OutputPollMs", "25"))
        this.timeoutMs := Integer(IniRead(this.config, "Timing", "TimeoutMs", "12000"))
        this.retryMs := Integer(IniRead(this.config, "Timing", "RetryMs", "5000"))
        if this.pollMs < 50 || this.pollMs > 1000 || this.outputPollMs < 10 || this.outputPollMs > 1000 || this.timeoutMs < 1000 || this.timeoutMs > 60000
            throw Error("Timing values out of range: PollMs 50..1000, TimeoutMs 1000..60000")
        if this.retryMs < 0 || this.retryMs >= this.timeoutMs
            throw Error("RetryMs must be 0 (off) or below TimeoutMs")
        ; Optional fallback only; default output is switched in-process.
        this.svv := A_ScriptDir "\tools\SoundVolumeView.exe"
        this.child := 0
        this.busy := false
        this.bridge := 0
        this.polling := false
        this.checkingOutput := false
        this.probeClient := 0
        this.timer := ObjBindMethod(this, "Poll")
        this.outputTimer := ObjBindMethod(this, "VerifyDefault")
        freq := 0
        DllCall("QueryPerformanceFrequency", "int64*", &freq)
        this.freq := freq
    }
    Now() {
        t := 0
        DllCall("QueryPerformanceCounter", "int64*", &t)
        return t * 1000 / this.freq
    }
    InitEvents() {
        if this.bridge
            this.bridge.Close()
        this.bridge := 0
        if this.endpoint = ""
            return ; Not known yet on a fresh PC; timer polling covers it.
        try this.bridge := AudioEventBridge(ObjBindMethod(this, "AudioChanged"), this.endpoint)
    }
    ; Finds the paired AirPods and their A2DP output on THIS PC.
    ; The Bluetooth address is the same on every PC; the endpoint ID is per-PC.
    ; Returns a short description when something was (or, write=false, would be) changed.
    Resolve(force := false, write := true) {
        notes := []
        paired := false
        if this.address && !force {
            try {
                this.bt.Bind(this.address)
                paired := true
            }
        }
        if !paired {
            pattern := this.name
            candidates := []
            for dev in this.bt.Paired() {
                if InStr(dev.name, "AirPods") || (pattern != "" && InStr(dev.name, pattern))
                    candidates.Push(dev)
            }
            if !candidates.Length
                throw Error("このPCにペアリング済みのAirPodsが見つかりません。Windowsの設定でAirPodsを一度ペアリングしてから起動し直してください。")
            ; Several AirPods paired: prefer the configured name, then the most recently used.
            pick := 0, best := ""
            for dev in candidates {
                score := (pattern != "" && dev.name = pattern ? "1" : "0") dev.lastUsed
                if !pick || StrCompare(score, best) > 0
                    pick := dev, best := score
            }
            if pick.address != this.address || pick.name != this.name
                notes.Push("device " pick.name " (" Format("{:012X}", pick.address) ")")
            this.address := pick.address
            this.addressText := Format("{:012X}", pick.address)
            this.name := pick.name
            this.bt.Bind(this.address)
        }
        valid := false
        if this.endpoint != "" {
            try valid := this.audio.Matches(this.audio.Device(this.endpoint), this.address)
        }
        if !valid {
            id := ""
            try id := this.audio.FindA2dp(this.address, 9)  ; ACTIVE | UNPLUGGED
            if id = ""
                try id := this.audio.FindA2dp(this.address, 15) ; any state
            if id != this.endpoint {
                this.endpoint := id
                notes.Push(id = "" ? "endpoint pending (found on first connect)" : "endpoint " id)
            }
        }
        if notes.Length && write {
            IniWrite(this.name, this.config, "Device", "Name")
            IniWrite(Format("{:012X}", this.address), this.config, "Device", "Address")
            IniWrite(this.endpoint, this.config, "Device", "EndpointId")
            this.InitEvents()
        }
        text := ""
        for n in notes
            text .= (A_Index > 1 ? "; " : "") n
        return text
    }
    Close() {
        this.busy := false
        SetTimer(this.timer, 0)
        SetTimer(this.outputTimer, 0)
        if this.bridge
            this.bridge.Close()
        this.probeClient := 0
        this.bt.Close()
    }
    AudioChanged(target, data, *) {
        if !this.busy
            return
        kind := data & 255
        state := data >> 8
        if target {
            this.Log("audio notification kind=" kind " state=" state)
        } else if kind = 4 || kind = 8 || (kind = 1 && state = 1)
            this.forceEndpointScan := true
        else
            return
        ; Already on AHK's STA: avoid another timer tick after a native event.
        if this.phase = "output"
            this.VerifyDefault()
        else
            this.Poll()
    }
    Log(message) {
        if this.diagnostic && StrLen(this.lines) < 65536
            this.lines .= Format("{:9.3f} ms  {}`n", this.Now() - this.started, message)
    }
    ValidateConfig() {
        if !this.address
            throw Error("config.ini needs a paired Bluetooth Address. See README-ja.md.")
        ; Empty EndpointId is allowed on a fresh PC: it is found by adapter identity on connect.
        if this.endpoint != "" && !RegExMatch(this.endpoint, "i)^\{0\.0\.0\.00000000\}\.\{[0-9a-f-]{36}\}$")
            throw Error("EndpointId is not a render MMDevice ID.")
    }
    ; Read-only: reports what would be used on this PC without writing config.ini.
    Check() {
        changes := this.Resolve(false, false)
        this.ValidateConfig()
        b := this.bt.Bind(this.address)
        line := "Configuration OK. device=" this.name " address=" Format("{:012X}", this.address)
            . " fConnected=" (NumGet(b, 20, "int") != 0)
        if this.endpoint != "" {
            d := this.audio.Device(this.endpoint)
            if !this.audio.Matches(d, this.address)
                throw Error("Endpoint is not the configured AirPods classic A2DP adapter.")
            line .= " endpointState=" this.audio.State(d)
        } else
            line .= " endpoint=pending"
        return line (changes != "" ? "`nWould update config.ini: " changes : "")
    }
    Connect(trigger := "hotkey") {
        if this.busy
            return
        this.busy := true
        this.started := this.Now()
        this.lines := "SESSION " FormatTime(, "yyyy-MM-dd HH:mm:ss") " poll=" this.pollMs " timeout=" this.timeoutMs "`n"
        this.connectedSeen := false
        this.polls := 0
        this.pollCost := 0
        this.lastState := -1
        this.lastProbeError := ""
        this.lastBtError := ""
        this.initialEndpoint := this.endpoint
        this.phase := "connection"
        this.forceEndpointScan := false
        this.lastEndpointScan := 0
        this.probeClient := 0
        this.ksAccepted := false
        this.ksRetried := false
        this.child := 0
        this.Log(trigger " received")
        this.Log("audio notifications=" (!!this.bridge))
        try {
            this.ValidateConfig()
            this.Log("device refresh requested (address cache)")
            try b := this.bt.Refresh()
            catch {
                this.Log("radio/device cache invalid; radio enumeration requested")
                b := this.bt.Bind(this.address)
            }
            this.Log("device found fConnected=" (NumGet(b, 20, "int") != 0))
            this.Log("enabled service enumeration requested")
            s := this.bt.Services(b)
            this.Log("HFP/HSP state checked; A2DP enabled=" s.Has(this.bt.sink))
            changed := false
            for g in this.bt.calls {
                if s.Has(g) {
                    this.Service(b, g, 0, "HFP/HSP disable")
                    changed := true
                } else
                    this.Log("HFP/HSP already disabled; skipped " g)
            }
            if changed {
                s := this.bt.Services(this.bt.Refresh())
                this.RequireStereoServices(s)
                this.Log("HFP/HSP disabled verified")
            }
            ; Already connected with usable A2DP: do not cycle service or disconnect.
            b := this.bt.Refresh()
            if NumGet(b, 20, "int") && s.Has(this.bt.sink) {
                this.Log("Bluetooth already connected; A2DP service operation skipped")
            } else if s.Has(this.bt.sink) {
                this.RequestReconnect(b)
            } else
                this.Service(b, this.bt.sink, 1, "A2DP enable")
            this.Log("connection/endpoint polling started")
            this.Poll() ; first observation immediately, no initial Sleep
        } catch as e
            this.Finish(false, e.Message)
    }
    RequireStereoServices(s) {
        for g in this.bt.calls {
            if s.Has(g)
                throw Error("Hands-Free remains enabled; refusing stereo success.")
        }
    }
    RequestReconnect(b) {
        try {
            state := 4
            try state := this.audio.State(this.audio.Device(this.endpoint))
            if state = 4 {
                id := this.audio.FindA2dp(this.address, 9)
                if id = ""
                    throw Error("No present A2DP adapter for reconnect.")
                this.endpoint := id
                this.InitEvents()
            }
            this.Log("A2DP KS one-shot reconnect requested")
            rc := this.audio.Reconnect(this.endpoint, this.address)
            this.Log("A2DP KS API returned " Format("0x{:08X}", rc & 0xffffffff))
            if rc < 0
                throw Error("KS reconnect rejected " Format("0x{:08X}", rc & 0xffffffff))
            this.ksAccepted := true
            return ; Request acceptance only; Poll verifies connection.
        } catch as e
            this.Log("direct reconnect unavailable: " e.Message)
        ; One compatibility fallback only when the direct request fails.
        this.Service(b, this.bt.sink, 0, "A2DP reconnect disable")
        this.audio.ks := 0
        this.audio.ksAdapterId := ""
        this.Service(this.bt.Refresh(), this.bt.sink, 1, "A2DP enable")
    }
    Service(b, guid, on, label) {
        this.Log(label " requested")
        begin := this.Now()
        rc := this.bt.SetService(b, guid, on)
        this.Log(label " Windows API returned " Format("0x{:08X}", rc) " duration=" Round(this.Now() - begin, 3) "ms")
        ; E_INVALIDARG is accepted ONLY after querying the actual desired service state.
        if rc = 0x80070057 || rc = 87 {
            s := this.bt.Services(this.bt.Refresh())
            if s.Has(guid) = !!on
                return
        }
        if rc != 0
            throw Error(label " failed: " Format("0x{:08X}", rc))
    }
    Poll() {
        if this.polling
            return
        this.polling := true
        try this.PollCore()
        finally this.polling := false
    }
    PollCore() {
        if !this.busy
            return
        begin := this.Now()
        this.polls++
        try {
            if this.Now() - this.started >= this.timeoutMs
                throw Error("Connection timeout. bluetoothConnected=" this.connectedSeen " ksRetried=" this.ksRetried " endpointState=" this.lastState " Last Bluetooth=" this.lastBtError " audio=" this.lastProbeError)
            connected := false
            try {
                b := this.bt.Refresh()
                connected := NumGet(b, 20, "int") != 0
                this.lastBtError := ""
            } catch as e {
                this.lastBtError := e.Message
            }
            if connected && !this.connectedSeen {
                this.Log("fConnected=true")
                this.connectedSeen := true
            }
            ; The one-shot request can be dropped while the AirPods are still handing
            ; off from another device. Re-issue the same request once (no service cycle).
            if !connected && !this.connectedSeen && this.ksAccepted && !this.ksRetried
                && this.retryMs && this.Now() - this.started >= this.retryMs {
                this.ksRetried := true
                try {
                    rc := this.audio.Reconnect(this.endpoint, this.address)
                    this.Log("A2DP KS one-shot reconnect re-requested; returned " Format("0x{:08X}", rc & 0xffffffff))
                } catch as e
                    this.Log("KS re-request failed: " e.Message)
            }
            ready := false
            try {
                state := 4
                try {
                    d := this.audio.Device(this.endpoint)
                    state := this.audio.State(d)
                }
                ; Cached UNPLUGGED endpoint is present and awaiting its link.
                ; Rescan on removal/events, plus a one-second safety fallback.
                if connected && state != 1 && (state = 4 || this.forceEndpointScan || this.Now() - this.lastEndpointScan >= 1000) {
                    this.forceEndpointScan := false
                    this.lastEndpointScan := this.Now()
                    this.Log("cached endpoint unavailable; active A2DP adapter scan requested")
                    id := this.audio.FindA2dp(this.address)
                    if id != "" {
                        if this.endpoint != id {
                            this.endpoint := id
                            this.InitEvents()
                        }
                        d := this.audio.Device(id)
                        state := this.audio.State(d)
                        this.Log("A2DP endpoint ID refreshed by exact Bluetooth adapter identity: " id)
                    }
                }
                if state != this.lastState {
                    this.Log("A2DP endpoint state=" state)
                    this.lastState := state
                }
                if connected && state = 1 {
                    if !this.audio.Matches(d, this.address)
                        throw Error("Configured endpoint identity/A2DP adapter mismatch. Reconfigure.")
                    this.Log("stereo WASAPI probe requested")
                    this.probeClient := this.audio.Probe(d)
                    this.Log("A2DP endpoint available; stereo stream Initialize succeeded")
                    ready := true
                }
            } catch as e {
                if this.lastProbeError != e.Message {
                    this.lastProbeError := e.Message
                    this.Log("audio not ready: " e.Message)
                }
            }
            if ready {
                s := this.bt.Services(this.bt.Refresh())
                this.RequireStereoServices(s)
                if !s.Has(this.bt.sink)
                    throw Error("A2DP service no longer enabled.")
                if !NumGet(this.bt.Refresh(), 20, "int")
                    throw Error("Bluetooth disconnected before output change.")
                if this.Now() - this.started >= this.timeoutMs
                    throw Error("Timeout before default output change.")
                if !this.audio.IsDefault(this.endpoint) {
                    ; Exact MMDevice ID, never friendly-name matching. Render only.
                    this.child := 0
                    this.phase := "output"
                    try {
                        this.Log("default output change requested (in-process)")
                        this.audio.SetDefault(this.endpoint)
                    } catch as e {
                        this.Log("in-process default change failed: " e.Message)
                        if !FileExist(this.svv)
                            throw Error("Default output change failed: " e.Message)
                        this.Log("default output change requested (SoundVolumeView fallback)")
                        Run('"' this.svv '" /SetDefault "' this.endpoint '" all', A_ScriptDir, "Hide", &pid)
                        this.child := pid
                    }
                    this.pollCost += this.Now() - begin
                    this.VerifyDefault()
                    return
                }
                this.Log("default output already selected; change skipped")
                this.FinalCheck()
                this.pollCost += this.Now() - begin
                this.Finish(true, "already connected and routed")
                return
            }
            this.pollCost += this.Now() - begin
            SetTimer(this.timer, -this.pollMs)
        } catch as e {
            this.pollCost += this.Now() - begin
            this.Finish(false, e.Message)
        }
    }
    FinalCheck() {
        if !NumGet(this.bt.Refresh(), 20, "int")
            throw Error("Bluetooth disconnected during output change.")
        d := this.audio.Device(this.endpoint)
        if this.audio.State(d) != 1 || !this.audio.Matches(d, this.address)
            throw Error("A2DP endpoint invalidated during output change.")
        this.Log("final endpoint identity/state verified")
        this.audio.CheckProbe(this.probeClient)
        this.Log("retained stereo stream valid (GetCurrentPadding)")
        s := this.bt.Services(this.bt.Refresh())
        this.RequireStereoServices(s)
        if !s.Has(this.bt.sink) || !this.audio.IsDefault(this.endpoint)
            throw Error("A2DP/default output verification failed.")
    }
    VerifyDefault() {
        if this.checkingOutput
            return
        this.checkingOutput := true
        try this.VerifyDefaultCore()
        finally this.checkingOutput := false
    }
    VerifyDefaultCore() {
        if !this.busy || this.phase != "output"
            return
        try {
            if this.audio.IsDefault(this.endpoint) {
                this.Log("default output changed (all render roles verified)")
                this.FinalCheck()
                this.Finish(true, "connected stereo and routed")
                return
            }
            if this.Now() - this.started >= this.timeoutMs {
                ; Bound the external process lifetime; no Bluetooth disconnect action.
                if this.child && ProcessExist(this.child)
                    ProcessClose(this.child)
                throw Error("Default output change timed out.")
            }
            SetTimer(this.outputTimer, -this.outputPollMs)
        } catch as e
            this.Finish(false, e.Message)
    }
    Finish(ok, message) {
        SetTimer(this.timer, 0)
        SetTimer(this.outputTimer, 0)
        elapsed := this.Now() - this.started
        this.Log((ok ? "SUCCESS " : "ERROR ") message)
        this.Log("poll count=" this.polls " total poll work=" Round(this.pollCost, 3) "ms")
        try {
            if ok && this.endpoint != this.initialEndpoint {
                IniWrite(this.endpoint, this.config, "Device", "EndpointId")
                this.Log("new endpoint ID cache saved")
            }
            summary := FormatTime(, "yyyy-MM-dd HH:mm:ss") " " (ok ? "SUCCESS" : "ERROR") " elapsed=" Round(elapsed, 3) "ms " message "`n"
            if this.diagnostic
                SaveLog(this.logDir "\diagnostic.log", this.lines "`n")
            if !ok
                SaveLog(this.logDir "\errors.log", summary)
        }
        this.probeClient := 0
        this.lastResult := ok
        this.busy := false
        if !ok
            TrayTip(FailureHint(message, this.connectedSeen), "AirPods Fast Connect", 3)
    }
}

; Short Japanese reason for the tray balloon; full detail stays in logs\errors.log.
FailureHint(message, connectedSeen := false) {
    if InStr(message, "radio unavailable")
        return "Bluetoothがオフです。オンにしてから再度押してください。"
    if InStr(message, "not paired") || InStr(message, "ペアリング")
        return "このPCでAirPodsがペアリングされていません。設定でペアリングしてください。"
    if InStr(message, "Connection timeout") && !connectedSeen
        return "AirPodsに届きませんでした。ケースから出しているか、近くにあるか確認してください。"
    return "接続できませんでした: " SubStr(message, 1, 120)
}

; Bounded support logs: one 512 KiB file plus one previous file.
SaveLog(path, text) {
    SplitPath(path, , &directory)
    DirCreate(directory)
    if FileExist(path) && FileGetSize(path) >= 524288 {
        if FileExist(path ".old")
            FileDelete(path ".old")
        FileMove(path, path ".old")
    }
    FileAppend(text, path, "UTF-8")
}
