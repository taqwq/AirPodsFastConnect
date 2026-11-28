; Adapted from BluetoothDeviceConnector (MIT; see LICENSE-original.txt).
class Bluetooth {
    __New() {
        this.dll := DllCall("LoadLibraryW", "wstr", A_WinDir "\System32\bthprops.cpl", "ptr")
        if !this.dll
            throw Error("Cannot load bthprops.cpl")
        this.sink := "{0000110b-0000-1000-8000-00805f9b34fb}"
        this.calls := ["{0000111e-0000-1000-8000-00805f9b34fb}", "{00001108-0000-1000-8000-00805f9b34fb}"]
        this.guids := Map()
        this.guids[this.sink] := Guid(this.sink)
        for s in this.calls
            this.guids[s] := Guid(s)
        this.radio := 0
        this.address := 0
    }
    Info(address := 0) {
        b := Buffer(560, 0)
        NumPut("uint", 560, b, 0)
        NumPut("int64", address, b, 8)
        return b
    }
    Close() {
        if this.radio
            DllCall("CloseHandle", "ptr", this.radio)
        this.radio := 0
    }
    Bind(address) {
        this.Close()
        params := Buffer(4, 0)
        NumPut("uint", 4, params)
        radio := 0
        h := DllCall("bthprops.cpl\BluetoothFindFirstRadio", "ptr", params, "ptr*", &radio, "ptr")
        if !h
            throw Error("Bluetooth radio unavailable. Turn Bluetooth on.")
        try {
            loop {
                b := this.Info(address)
                rc := DllCall("bthprops.cpl\BluetoothGetDeviceInfo", "ptr", radio, "ptr", b, "uint")
                if rc = 0 && NumGet(b, 28, "int") {
                    this.radio := radio
                    this.address := address
                    return b
                }
                DllCall("CloseHandle", "ptr", radio)
                radio := 0
                if !DllCall("bthprops.cpl\BluetoothFindNextRadio", "ptr", h, "ptr*", &radio)
                    break
            }
        } finally DllCall("bthprops.cpl\BluetoothFindRadioClose", "ptr", h)
        throw Error("Configured Bluetooth address is not paired on an available radio.")
    }
    ; Paired (authenticated) classic devices on all radios: [{address, name, lastUsed}].
    Paired() {
        size := A_PtrSize = 8 ? 40 : 32
        p := Buffer(size, 0)
        NumPut("uint", size, p, 0)
        NumPut("int", 1, p, 4)   ; fReturnAuthenticated
        NumPut("int", 1, p, 8)   ; fReturnRemembered
        NumPut("int", 0, p, 12)  ; fReturnUnknown
        NumPut("int", 1, p, 16)  ; fReturnConnected
        NumPut("int", 0, p, 20)  ; fIssueInquiry: no radio scan, cached list only
        result := []
        seen := Map()
        b := this.Info()
        h := DllCall("bthprops.cpl\BluetoothFindFirstDevice", "ptr", p, "ptr", b, "ptr")
        if !h
            return result
        try {
            loop {
                address := NumGet(b, 8, "int64")
                if NumGet(b, 28, "int") && !seen.Has(address) {
                    seen[address] := true
                    t := b.Ptr + 48 ; stLastUsed SYSTEMTIME -> sortable text
                    lastUsed := Format("{:04}{:02}{:02}{:02}{:02}{:02}", NumGet(t, 0, "ushort"), NumGet(t, 2, "ushort")
                        , NumGet(t, 6, "ushort"), NumGet(t, 8, "ushort"), NumGet(t, 10, "ushort"), NumGet(t, 12, "ushort"))
                    result.Push({address: address, name: StrGet(b.Ptr + 64, 248, "UTF-16"), lastUsed: lastUsed})
                }
                b := this.Info()
                if !DllCall("bthprops.cpl\BluetoothFindNextDevice", "ptr", h, "ptr", b)
                    break
            }
        } finally DllCall("bthprops.cpl\BluetoothFindDeviceClose", "ptr", h)
        return result
    }
    Refresh() {
        b := this.Info(this.address)
        rc := DllCall("bthprops.cpl\BluetoothGetDeviceInfo", "ptr", this.radio, "ptr", b, "uint")
        if rc != 0
            throw Error("BluetoothGetDeviceInfo: " Format("0x{:08X}", rc))
        return b
    }
    Services(b) {
        count := 32
        buf := Buffer(count * 16, 0)
        rc := DllCall("bthprops.cpl\BluetoothEnumerateInstalledServices", "ptr", this.radio, "ptr", b, "uint*", &count, "ptr", buf, "uint")
        if rc = 234 {
            buf := Buffer(count * 16, 0)
            rc := DllCall("bthprops.cpl\BluetoothEnumerateInstalledServices", "ptr", this.radio, "ptr", b, "uint*", &count, "ptr", buf, "uint")
        }
        if rc != 0
            throw Error("Cannot check enabled services: " Format("0x{:08X}", rc))
        result := Map()
        text := Buffer(78, 0)
        loop count {
            DllCall("ole32\StringFromGUID2", "ptr", buf.Ptr + (A_Index - 1) * 16, "ptr", text, "int", 39)
            result[StrLower(StrGet(text, "UTF-16"))] := true
        }
        return result
    }
    SetService(b, guid, on) {
        return DllCall("bthprops.cpl\BluetoothSetServiceState", "ptr", this.radio, "ptr", b, "ptr", this.guids[guid], "uint", on, "uint")
    }
}
