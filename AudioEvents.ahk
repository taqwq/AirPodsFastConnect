class AudioEventBridge {
    static module := 0
    __New(callback, endpointId) {
        this.handle := 0
        this.message := 0x8001
        this.callback := callback
        this.dll := A_ScriptDir "\AudioEvents-x64.dll"
        if A_PtrSize != 8 || !FileExist(this.dll)
            throw Error("Native audio notifications unavailable; using timer fallback.")
        if !AudioEventBridge.module
            AudioEventBridge.module := DllCall("LoadLibraryW", "wstr", this.dll, "ptr")
        if !AudioEventBridge.module
            throw Error("Cannot load audio event bridge.")
        OnMessage(this.message, this.callback)
        handle := 0
        rc := DllCall(this.dll "\AudioEventsStart", "ptr", A_ScriptHwnd, "uint", this.message,
            "wstr", endpointId, "ptr*", &handle, "cdecl int")
        if rc < 0 {
            OnMessage(this.message, this.callback, 0)
            throw Error("Audio notifications: " Format("0x{:08X}", rc & 0xffffffff))
        }
        this.handle := handle
    }
    Close() {
        if this.handle {
            DllCall(this.dll "\AudioEventsStop", "ptr", this.handle, "cdecl")
            this.handle := 0
            OnMessage(this.message, this.callback, 0)
        }
        ; Keep DLL loaded until process exit, including any COM callback tail.
    }
}
