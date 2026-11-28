; Public Core Audio interfaces. COM objects are owned on the AHK STA thread.
class WindowsAudio {
    __New() {
        this.enum := ComObject("{BCDE0395-E52F-467C-8E3D-C4579291692E}", "{A95664D2-9614-4F35-A746-DE8DB63617E6}")
        this.audioIID := Guid("{1CB9AD4C-DBFA-4C32-B178-C2F568A703B2}")
        this.topologyIID := Guid("{2A07407E-6497-4A18-9787-32F79BD0D98F}")
        this.instance := this.Key("{78C34FC8-104A-4ACA-9EA4-524D52996E57}", 256)
        this.ksIID := Guid("{28F54685-06FD-11D2-B27A-00A0C9223196}")
        this.reconnectProperty := Buffer(24, 0)
        btAudio := Guid("{7FA06C40-B8F6-4C7E-8556-E8C33A12E54D}")
        DllCall("RtlMoveMemory", "ptr", this.reconnectProperty, "ptr", btAudio, "uptr", 16)
        NumPut("uint", 0, "uint", 1, this.reconnectProperty, 16) ; ONESHOT_RECONNECT=0, GET=1
        this.ks := 0
        this.ksAdapterId := ""
    }
    Key(g, pid) {
        b := Buffer(20, 0)
        DllCall("RtlMoveMemory", "ptr", b, "ptr", Guid(g), "uptr", 16)
        NumPut("uint", pid, b, 16)
        return b
    }
    Device(id) {
        p := 0
        ComCall(5, this.enum, "wstr", id, "ptr*", &p)
        return ComValue(13, p, 1)
    }
    Id(d) {
        p := 0
        ComCall(5, d, "ptr*", &p)
        try return StrGet(p, "UTF-16")
        finally DllCall("ole32\CoTaskMemFree", "ptr", p)
    }
    State(d) {
        s := 0
        ComCall(6, d, "uint*", &s)
        return s
    }
    Property(d, key) {
        p := 0
        ComCall(4, d, "uint", 0, "ptr*", &p)
        store := ComValue(13, p, 1)
        v := Buffer(A_PtrSize = 8 ? 24 : 16, 0)
        ComCall(5, store, "ptr", key, "ptr", v)
        try return NumGet(v, 0, "ushort") = 31 ? StrGet(NumGet(v, 8, "ptr"), "UTF-16") : ""
        finally DllCall("ole32\PropVariantClear", "ptr", v)
    }
    AdapterId(d) {
        ; Endpoint topology connector 0 leads to the underlying audio adapter.
        p := 0
        ComCall(3, d, "ptr", this.topologyIID, "uint", 23, "ptr", 0, "ptr*", &p)
        topology := ComValue(13, p, 1)
        p := 0
        ComCall(4, topology, "uint", 0, "ptr*", &p)
        connector := ComValue(13, p, 1)
        p := 0
        ComCall(10, connector, "ptr*", &p)
        try adapterId := StrGet(p, "UTF-16")
        finally DllCall("ole32\CoTaskMemFree", "ptr", p)
        return adapterId
    }
    AdapterInstance(d) {
        return this.Property(this.Device(this.AdapterId(d)), this.instance)
    }
    PrepareReconnect(endpointId, address) {
        d := this.Device(endpointId)
        adapterId := this.AdapterId(d)
        adapter := this.Device(adapterId)
        if !this.AdapterMatches(this.Property(adapter, this.instance), address)
            throw Error("Refusing reconnect on a non-target/non-A2DP adapter.")
        if this.ksAdapterId = adapterId && this.ks
            return
        this.ks := 0
        this.ksAdapterId := ""
        p := 0
        ComCall(3, adapter, "ptr", this.ksIID, "uint", 23, "ptr", 0, "ptr*", &p)
        this.ks := ComValue(13, p, 1)
        this.ksAdapterId := adapterId
    }
    Reconnect(endpointId, address) {
        this.PrepareReconnect(endpointId, address)
        bytes := 0
        ; Public KS filter property: no payload, GET request, request acceptance only.
        return ComCall(3, this.ks, "ptr", this.reconnectProperty, "uint", 24, "ptr", 0, "uint", 0, "uint*", &bytes, "int")
    }
    List(mask := 1) {
        p := 0
        ComCall(3, this.enum, "int", 0, "uint", mask, "ptr*", &p) ; eRender
        collection := ComValue(13, p, 1)
        count := 0
        ComCall(3, collection, "uint*", &count)
        result := []
        loop count {
            p := 0
            ComCall(4, collection, "uint", A_Index - 1, "ptr*", &p)
            d := ComValue(13, p, 1)
            item := {id: this.Id(d), adapter: ""}
            try item.adapter := this.AdapterInstance(d)
            result.Push(item)
        }
        return result
    }
    Matches(d, address) {
        return this.AdapterMatches(this.AdapterInstance(d), address)
    }
    AdapterMatches(instance, address) {
        adapter := StrLower(instance)
        ; Require a classic Bluetooth Audio Sink adapter AND the configured address.
        ; Friendly names and channel counts alone do not establish device identity.
        return InStr(adapter, "0000110b-0000-1000-8000-00805f9b34fb")
            && InStr(adapter, StrLower(Format("{:012X}", address)))
    }
    FindA2dp(address, mask := 1) {
        matches := []
        for item in this.List(mask) {
            if this.AdapterMatches(item.adapter, address)
                matches.Push(item.id)
        }
        if matches.Length > 1
            throw Error("Multiple active A2DP endpoints for configured address; refusing ambiguous output.")
        return matches.Length = 1 ? matches[1] : ""
    }
    Probe(d) {
        p := 0
        rc := ComCall(3, d, "ptr", this.audioIID, "uint", 23, "ptr", 0, "ptr*", &p, "int")
        if rc < 0 || !p
            throw Error("WASAPI Activate failed HRESULT=" Format("0x{:08X}", rc & 0xffffffff) " nullClient=" (!p))
        client := ComValue(13, p, 1)
        fmt := 0
        ComCall(8, client, "ptr*", &fmt) ; IAudioClient::GetMixFormat
        try {
            channels := NumGet(fmt, 2, "ushort")
            if channels != 2
                throw Error("Selected endpoint is not stereo (channels=" channels ").")
            ; Shared stream, no Start(), no playback, no capture.
            ComCall(3, client, "int", 0, "uint", 0, "int64", 0, "int64", 0, "ptr", fmt, "ptr", 0)
            return client
        } finally DllCall("ole32\CoTaskMemFree", "ptr", fmt)
    }
    CheckProbe(client) {
        padding := 0
        ComCall(6, client, "uint*", &padding)
    }
    DefaultId(role) {
        p := 0
        ComCall(4, this.enum, "int", 0, "int", role, "ptr*", &p)
        return this.Id(ComValue(13, p, 1))
    }
    ; In-process default switch (IPolicyConfig, used by Windows' own Sound settings).
    ; Avoids launching an external process; caller verifies with IsDefault().
    SetDefault(id) {
        if !this.HasOwnProp("policy") || !this.policy
            this.policy := ComObject("{870AF99C-171D-4F9E-AF0D-E63DF40C2BC9}", "{F8679F50-850A-41CF-9C72-430F290290C8}")
        loop 3
            ComCall(13, this.policy, "wstr", id, "int", A_Index - 1) ; SetDefaultEndpoint(eConsole/eMultimedia/eCommunications)
    }
    IsDefault(id) {
        loop 3 {
            try {
                if this.DefaultId(A_Index - 1) != id
                    return false
            } catch
                return false
        }
        return true
    }
}

Guid(s) {
    b := Buffer(16, 0)
    hr := DllCall("ole32\CLSIDFromString", "wstr", s, "ptr", b, "int")
    if hr < 0
        throw Error("Invalid GUID: " s)
    return b
}
