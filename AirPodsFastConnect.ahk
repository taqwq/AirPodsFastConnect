#Requires AutoHotkey v2.0
#SingleInstance Off
#Include WindowsAudio.ahk
#Include Bluetooth.ahk
#Include AudioEvents.ahk
#Include Connector.ahk

Persistent()
SetWorkingDir(A_ScriptDir)
mode := A_Args.Length ? A_Args[1] : ""
try {
    if mode != "" && mode != "--check" && mode != "--setup"
        throw Error("Supported options: --check (read-only), --setup (detect AirPods on this PC). Run without arguments for resident mode.")
    ; Acquire before initialization so repeated launches do not duplicate resources.
    if mode = "" {
        residentMutex := DllCall("CreateMutexW", "ptr", 0, "int", 0, "wstr", "Local\AirPodsFastConnectResident-v1", "ptr")
        if !residentMutex
            throw Error("Cannot create resident mutex.")
        if A_LastError = 183
            ExitApp()
    }
    app := Connector()
    OnExit((*) => app.Close())
    if mode = "--check" {
        FileAppend(app.Check() "`n", "*")
        ExitApp()
    }
    if mode = "--setup" {
        changes := app.Resolve(true)
        app.ValidateConfig()
        FileAppend("Setup OK. device=" app.name " address=" Format("{:012X}", app.address)
            . " endpoint=" (app.endpoint = "" ? "pending" : app.endpoint) "`n", "*")
        ExitApp()
    }
    ; First run on another PC (or after re-pairing): detect and save automatically.
    changes := app.Resolve()
    app.ValidateConfig()
    if changes != ""
        TrayTip(app.name " をこのPC用に設定しました。Ctrl+Alt+Pで接続します。", "AirPods Fast Connect", 1)
    Hotkey("^!p", (*) => app.Connect())
    A_TrayMenu.Delete()
    A_TrayMenu.Add("接続 Ctrl+Alt+P", (*) => app.Connect())
    A_TrayMenu.Add("AirPodsを再検出", Redetect)
    A_TrayMenu.Add("ログを開く", (*) => Run(app.logDir))
    A_TrayMenu.Add("終了", (*) => ExitApp())
    A_IconTip := "AirPods Fast Connect 1.1 — Ctrl+Alt+P"
    try app.bt.Bind(app.address)
    try app.audio.PrepareReconnect(app.endpoint, app.address)
    app.InitEvents()
} catch as e {
    try SaveLog(A_ScriptDir "\logs\errors.log", FormatTime(, "yyyy-MM-dd HH:mm:ss") " STARTUP ERROR " e.Message "`n" e.Stack "`n")
    if mode != "" {
        FileAppend(e.Message "`n", "*")
        ExitApp(1)
    }
    TrayTip("起動できませんでした: " SubStr(e.Message, 1, 150), "AirPods Fast Connect", 3)
    SetTimer((*) => ExitApp(1), -8000)
}

Redetect(*) {
    global app
    if app.busy
        return
    try {
        changes := app.Resolve(true)
        try app.audio.PrepareReconnect(app.endpoint, app.address)
        TrayTip(app.name " (" Format("{:012X}", app.address) ")" (changes != "" ? " を設定しました。" : " のままです。"), "AirPods Fast Connect", 1)
    } catch as e
        TrayTip(SubStr(e.Message, 1, 150), "AirPods Fast Connect", 3)
}
