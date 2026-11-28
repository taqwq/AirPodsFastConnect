#Warn All, StdOut
#Warn LocalSameAsGlobal, Off
#Requires AutoHotkey v2.0
; Mock tests: no Bluetooth or audio changes. Run:
;   AutoHotkey64.exe /ErrorStdOut tests\Connector-tests.ahk
#Include ..\WindowsAudio.ahk
#Include ..\Bluetooth.ahk
#Include ..\AudioEvents.ahk
#Include ..\Connector.ahk

class FakeBT {
    __New(connected, hfp := false, rc := 0) {
        this.connected := connected
        this.sink := "sink"
        this.calls := ["hfp", "hsp"]
        this.enabled := Map("sink", true)
        if hfp
            this.enabled["hfp"] := true
        this.operations := []
        this.rc := rc
        this.pairedList := []
        this.pairedAddresses := Map(1, true)
    }
    Refresh() {
        b := Buffer(560, 0)
        NumPut("int", this.connected, b, 20)
        return b
    }
    Bind(address) {
        if !this.pairedAddresses.Has(address)
            throw Error("Configured Bluetooth address is not paired on an available radio.")
        return this.Refresh()
    }
    Paired() => this.pairedList
    Services(*) => this.enabled
    SetService(b, g, on) {
        this.operations.Push(g ":" on)
        if this.rc
            return this.rc
        if on
            this.enabled[g] := true
        else if this.enabled.Has(g)
            this.enabled.Delete(g)
        return 0
    }
}
class FakeAudio {
    __New(matches := true, stereo := true) {
        this.identityMatches := matches
        this.stereo := stereo
        this.probes := 0
        this.requests := 0
        this.reconnectRc := 0
        this.defaultSet := true
        this.setDefaults := 0
    }
    Device(*) => 1
    State(*) => 1
    Matches(*) => this.identityMatches
    FindA2dp(*) => ""
    Probe(*) {
        this.probes++
        if !this.stereo
            throw Error("mono endpoint")
        return 2
    }
    CheckProbe(*) {
    }
    IsDefault(*) => this.defaultSet
    SetDefault(*) {
        this.setDefaults++
        this.defaultSet := true
    }
    Reconnect(*) {
        this.requests++
        return this.reconnectRc
    }
}
class TestConnector extends Connector {
    __New(bt, audio) {
        this.bt := bt
        this.audio := audio
        this.address := 1
        this.name := "AirPods Pro"
        this.endpoint := "test"
        this.config := A_Temp "\apfc-test-config.ini"
        this.diagnostic := true
        this.pollMs := 100
        this.outputPollMs := 25
        this.timeoutMs := 12000
        this.retryMs := 5000
        this.svv := A_Temp "\no-such-svv.exe"
        this.child := 0
        this.busy := false
        this.bridge := 0
        this.polling := false
        this.checkingOutput := false
        this.timer := ObjBindMethod(this, "Poll")
        this.outputTimer := ObjBindMethod(this, "VerifyDefault")
        f := 0
        DllCall("QueryPerformanceFrequency", "int64*", &f)
        this.freq := f
    }
    ValidateConfig() {
    }
    InitEvents() {
    }
    Finish(ok, message) {
        SetTimer(this.timer, 0)
        SetTimer(this.outputTimer, 0)
        this.result := ok
        this.message := message
        this.busy := false
    }
    Advance(ms) {
        this.started -= ms
        this.Poll()
    }
    Expire() => this.Advance(this.timeoutMs + 1)
}
class InvalidatedAudio extends FakeAudio {
    CheckProbe(*) {
        throw Error("stream invalidated")
    }
}
class RemapAudio extends FakeAudio {
    Device(id) => id
    State(id) => id = "test" ? 4 : 1
    FindA2dp(*) => "newid"
}
class FreshPcAudio extends FakeAudio {
    Device(id) {
        if id != "pc2"
            throw Error("not found")
        return id
    }
    FindA2dp(*) => "pc2"
}
class RaceBT extends FakeBT {
    __New() {
        super.__New(1)
        this.refreshCount := 0
    }
    Refresh() {
        this.refreshCount++
        if this.refreshCount >= 5
            this.connected := 0
        return super.Refresh()
    }
}
results := ""
Assert(value, label) {
    global results
    if !value
        throw Error("FAILED " label)
    results .= "PASS " label "`n"
}
try {
    ; --- original 1.0 behaviour ---
    t := TestConnector(FakeBT(32), FakeAudio())
    t.Connect()
    Assert(t.result && t.bt.operations.Length = 0 && t.audio.probes = 1, "already connected: zero service operations; BOOL nonzero handled; single Initialize")
    t := TestConnector(FakeBT(1), InvalidatedAudio())
    t.Connect()
    Assert(!t.result, "retained stream invalidation prevents success")
    t := TestConnector(FakeBT(1, true), FakeAudio())
    t.Connect()
    Assert(t.result && t.bt.operations.Length = 1 && t.bt.operations[1] = "hfp:0", "only enabled Hands-Free service disabled")
    t := TestConnector(FakeBT(0), FakeAudio())
    t.Connect()
    Assert(t.busy && t.audio.probes = 0 && t.bt.operations.Length = 0 && t.audio.requests = 1, "KS acceptance plus active endpoint cannot succeed while Bluetooth disconnected; no service cycle")
    t.AudioChanged(0, 257)
    Assert(t.busy && t.audio.probes = 0, "ACTIVE event cannot bypass Bluetooth connection verification")
    t.Expire()
    Assert(!t.result, "unreachable/closed-device model times out without success")
    t := TestConnector(FakeBT(1), FakeAudio(false))
    t.Connect()
    t.Expire()
    Assert(!t.result && t.audio.probes = 0, "wrong A2DP identity rejected before probing/routing")
    t := TestConnector(FakeBT(1), FakeAudio(true, false))
    t.Connect()
    t.Expire()
    Assert(!t.result, "mono/Hands-Free output cannot succeed")
    t := TestConnector(FakeBT(0, false, 5), FakeAudio())
    t.audio.reconnectRc := -1
    t.Connect()
    Assert(!t.result && t.bt.operations.Length = 1, "API failure stops; no blind retry loop")
    t := TestConnector(FakeBT(1), RemapAudio())
    t.Connect()
    Assert(t.result && t.endpoint = "newid" && t.bt.operations.Length = 0, "recreated endpoint resolved without Bluetooth service cycle")
    t := TestConnector(RaceBT(), FakeAudio())
    t.Connect()
    Assert(!t.result, "disconnect during final verification prevents success")
    a := FakeAudio()
    a.reconnectRc := 0x80070032 - 0x100000000
    t := TestConnector(FakeBT(0), a)
    t.Connect()
    Assert(t.busy && t.bt.operations.Length = 2 && a.requests = 1, "rejected KS request uses only one compatibility service cycle")
    t.Expire()
    Assert(a.requests = 1, "no KS re-request after the compatibility service cycle")

    ; --- 1.1 additions ---
    t := TestConnector(FakeBT(0), FakeAudio())
    t.Connect()
    t.Advance(2000)
    Assert(t.busy && t.audio.requests = 1, "no KS re-request before RetryMs")
    t.Advance(3500)
    Assert(t.busy && t.audio.requests = 2 && t.bt.operations.Length = 0, "one KS re-request after RetryMs; no service cycle")
    t.Advance(1000)
    t.Advance(1000)
    Assert(t.audio.requests = 2, "KS re-request is not repeated")
    t.bt.connected := 1
    t.Poll()
    Assert(t.result, "connection after re-request succeeds")
    t := TestConnector(FakeBT(0), FakeAudio())
    t.retryMs := 0
    t.Connect()
    t.Advance(6000)
    Assert(t.audio.requests = 1, "RetryMs=0 disables re-request")
    t := TestConnector(FakeBT(1), FakeAudio())
    t.audio.defaultSet := false
    t.Connect()
    Assert(t.result && t.audio.setDefaults = 1 && t.child = 0, "default output switched in-process; no external process")
    ; Fresh PC: configured address unknown, AirPods paired under same name.
    bt := FakeBT(0)
    bt.pairedAddresses := Map(7, true, 9, true)
    bt.pairedList := [{address: 9, name: "iPhone", lastUsed: "20261101000000"}
        , {address: 7, name: "AirPods Pro", lastUsed: "20261120000000"}]
    t := TestConnector(bt, FreshPcAudio())
    t.address := 0, t.endpoint := ""
    changes := t.Resolve(false, false)
    Assert(t.address = 7 && t.endpoint = "pc2" && InStr(changes, "AirPods Pro"), "fresh PC: AirPods and per-PC output detected")
    changes := t.Resolve(false, false)
    Assert(changes = "", "already-resolved config reports no change")
    bt.pairedList := [{address: 9, name: "iPhone", lastUsed: "20261101000000"}]
    bt.pairedAddresses := Map(9, true)
    t := TestConnector(bt, FreshPcAudio())
    t.address := 0
    threw := false
    try t.Resolve(false, false)
    catch
        threw := true
    Assert(threw, "no paired AirPods: clear error, nothing chosen")
    Assert(InStr(FailureHint("Connection timeout. x", false), "届きません") && InStr(FailureHint("Bluetooth radio unavailable. Turn Bluetooth on."), "オフ"), "tray hints explain common failures")
} catch as e {
    FileAppend(results e.Message "`n" e.Stack "`n", "*", "UTF-8")
    ExitApp(1)
}
FileAppend(results, "*", "UTF-8")
ExitApp()
