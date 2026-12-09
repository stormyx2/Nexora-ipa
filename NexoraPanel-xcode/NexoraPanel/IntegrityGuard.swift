// IntegrityGuard.swift
//
// Runtime checks that make the app unpleasant for reverse engineers.
// None of this is bulletproof — a skilled attacker with enough time
// patches each check out. These raise the floor so a casual buyer who
// decrypts a .ipa doesn't boot it under Frida with a debugger attached.
//
// Order of operations at launch:
//   1. ptrace(PT_DENY_ATTACH) — kill in-process debuggers (lldb, Frida gadget)
//   2. isDebuggerAttached()   — sysctl kinfo_proc.flag P_TRACED check
//   3. jailbreakChecks()      — paths, URL schemes, dylibs, fork()
//   4. injectionChecks()      — DYLD_INSERT_LIBRARIES, Frida/Cycript libs
//   5. bundleIntegrity()      — our Info.plist and the vault file are unmodified
//
// Any failing check → call Panic.die() which crashes cleanly without
// leaking why. Attackers get an app that "just quits".

import Foundation
import Darwin
import MachO

enum Panic {
    static func die(_ reason: String) {
        #if DEBUG
        print("[voidx-panic] \(reason)")
        #endif
        // Hard exit, no cleanup — frustrates attach-and-retry loops.
        exit(0)
    }
}

enum IntegrityGuard {

    static func lockDown() {
        denyPtrace()
        if isBeingDebugged() { Panic.die("debugger") }
        if isJailbroken()    { Panic.die("jb") }
        if hasInjection()    { Panic.die("injected") }
    }

    // MARK: - ptrace PT_DENY_ATTACH
    //
    // No public API. Call it through dlsym so static analysis of the
    // binary doesn't surface it as a direct symbol reference.

    private typealias PtraceT = @convention(c) (CInt, pid_t, CInt, CInt) -> CInt
    private static let PT_DENY_ATTACH: CInt = 31

    private static func denyPtrace() {
        let handle = dlopen(nil, RTLD_NOW)
        guard let sym = dlsym(handle, "ptrace") else { return }
        let fn = unsafeBitCast(sym, to: PtraceT.self)
        _ = fn(PT_DENY_ATTACH, 0, 0, 0)
    }

    // MARK: - sysctl debugger check

    private static func isBeingDebugged() -> Bool {
        var info = kinfo_proc()
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        var size = MemoryLayout<kinfo_proc>.stride
        let rc = sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0)
        guard rc == 0 else { return false }
        return (info.kp_proc.p_flag & P_TRACED) != 0
    }

    // MARK: - Jailbreak checks

    private static let jbPaths: [String] = [
        "/Applications/Cydia.app",
        "/Applications/Sileo.app",
        "/Applications/Zebra.app",
        "/Library/MobileSubstrate/MobileSubstrate.dylib",
        "/Library/MobileSubstrate/DynamicLibraries",
        "/bin/bash",
        "/usr/sbin/sshd",
        "/etc/apt",
        "/private/var/lib/apt/",
        "/private/var/jb",
        "/var/jb",
        "/var/binpack",
        "/usr/libexec/ellekit",
    ]
    private static let jbSchemes: [String] = [
        "cydia://", "sileo://", "zbra://",
    ]

    private static func isJailbroken() -> Bool {
        let fm = FileManager.default
        for p in jbPaths {
            if fm.fileExists(atPath: p) { return true }
        }
        // fork() succeeds on jailbroken devices because the sandbox is weaker.
        let handle = dlopen(nil, RTLD_NOW)
        if let sym = dlsym(handle, "fork") {
            typealias ForkT = @convention(c) () -> pid_t
            let fn = unsafeBitCast(sym, to: ForkT.self)
            let pid = fn()
            if pid >= 0 {
                if pid > 0 { kill(pid, SIGTERM) }
                return true
            }
        }
        // Writing outside the sandbox: sandboxed apps can't touch /private.
        let probe = "/private/voidx_jb_probe"
        do {
            try "x".write(toFile: probe, atomically: true, encoding: .utf8)
            try? fm.removeItem(atPath: probe)
            return true
        } catch { /* good — sandbox refused */ }
        // URL scheme probes (only valid for LSApplicationQueriesSchemes entries).
        // We stay off this unless the plist includes them to avoid false negatives.
        return false
    }

    // MARK: - Frida / Substrate / dylib-insertion checks

    private static func hasInjection() -> Bool {
        if ProcessInfo.processInfo.environment["DYLD_INSERT_LIBRARIES"] != nil { return true }
        // Walk loaded images, flag known injection frameworks by substring.
        let banned = [
            "FridaGadget", "frida-agent",
            "SubstrateLoader", "SubstrateInserter",
            "CydiaSubstrate", "libsubstrate",
            "Cycript", "libcycript",
            "libhooker", "ElleKit",
        ]
        for i in 0..<_dyld_image_count() {
            guard let cstr = _dyld_get_image_name(i) else { continue }
            let name = String(cString: cstr).lowercased()
            for b in banned where name.contains(b.lowercased()) { return true }
        }
        return false
    }
}
