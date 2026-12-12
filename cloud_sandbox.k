namespace cloud_sandbox;
import std;
import net;
import .internal.sb_rpc;
import .internal.sb_pb;
struct Pod { name: u8[..63] = "", uid: u8[..128] = "", space: u8[..63] = "", attempt: i64 = 0, }
struct State { pod: Pod = Pod { .. }, id: u8[..128] = "", ready: bool = false, stopped: bool = false, }
fn sandbox_diagnostic(rc: i64) -> const u8[:] {
    if rc == 0 { return "ok"; } if rc == 1 { return "invalid transition or metadata"; } if rc == 2 { return "RPC outcome unknown, reconcile"; } if rc == 3 { return "invalid runtime reply"; } return "runtime refused";
}
fn valid(s: const u8[:]) -> bool {
    if s.len == 0 || s[0] == 45 || s[s.len - 1] == 45 { return false; }
    for c in s { if !(c >= 97 && c <= 122) && !(c >= 48 && c <= 57) && c != 45 { return false; } } return true;
}
fn field(dst: u8[>..]&, tag: u8, data: const u8[:]) {
    dst.push(tag); sb_pb::put(dst, data.len as u64); dst.append(data);
}
fn metadata(p: const Pod&) -> u8[>..] {
    var m = str(""); field(m, 10, p.name); field(m, 18, p.uid); field(m, 26, p.space); if p.attempt > 0 { m.push(32); sb_pb::put(m, p.attempt as u64); } return m;
}
fn payload(raw: const u8[:], out: u8[>..]&) -> bool {
    var fs: sb_pb::Field[>..] = []; var pos = 0;
    if sb_pb::parse_message(raw, 0, fs, pos) != 0 { return false; }
    for f in fs { if f.number == 1 { if f.wire != 2 || f.stop == f.payload || out.len != 0 { return false; } out.append(raw[f.payload..f.stop]); } }
    return out.len > 0;
}
fn matches(raw: const u8[:], p: const Pod&) -> bool {
    var fs: sb_pb::Field[>..] = []; var pos = 0; if sb_pb::parse_message(raw, 0, fs, pos) != 0 { return false; }
    var seen = [false, false, false, false];
    for f in fs { if f.number <= 4 {
        let i = f.number - 1; if seen[i] { return false; } seen[i] = true;
        if i == 3 { if f.wire != 0 || f.bits != p.attempt as u64 { return false; } }
        else { let data = raw[f.payload..f.stop]; if f.wire != 2 || (i == 0 && data != p.name[..]) || (i == 1 && data != p.uid[..]) || (i == 2 && data != p.space[..]) { return false; } }
    } }
    return seen[0] && seen[1] && seen[2] && (seen[3] || p.attempt == 0);
}
fn observe(raw: const u8[:], s: State&) -> i64 {
    if s.id.len == 0 || s.stopped || raw.len > 65530 { return 1; }
    var msg = str(""); if !payload(raw, msg) { return 3; }
    var fs: sb_pb::Field[>..] = []; var pos = 0; if sb_pb::parse_message(msg, 0, fs, pos) != 0 { return 3; }
    var id = false; var meta = false; var state = false; var ready = true;
    for f in fs {
        if f.number == 1 { if id || f.wire != 2 || msg[f.payload..f.stop] != s.id[..] { return 3; } id = true; }
        if f.number == 2 { if meta || f.wire != 2 || !matches(msg[f.payload..f.stop], s.pod) { return 3; } meta = true; }
        if f.number == 3 { if state || f.wire != 0 || f.bits > 1 { return 3; } state = true; ready = f.bits == 0; }
    }
    if !id || !meta { return 3; } s.ready = ready; return 0;
}
fn exchange(fd: i64, method: const u8[:], req: const u8[:], ms: i64, reply: u8[>..]&) -> i64 {
    var status = -1; let rc = sb_rpc::unary(fd, str("/runtime.v1.RuntimeService/", method), req, 65530, ms, reply, status);
    if status > 0 { return 4; } if rc != 0 || status != 0 { return 2; } return 0;
}
// A replay polls the original ID. Never silently replace a different pod.
fn launch_isolated(fd: i64, p: const Pod&, ms: i64, s: State&) -> i64 {
    if fd <= 0 { return 1; } defer net::close(fd);
    if ms < 1 || ms > 60000 || !valid(p.name) || !valid(p.uid) || !valid(p.space) || p.attempt < 0 || p.attempt > 4294967295 || s.stopped { return 1; }
    var req = str(""); var reply = str("");
    if s.id.len > 0 {
        if metadata(p) != metadata(s.pod) { return 1; } field(req, 10, s.id);
        let rc = exchange(fd, "PodSandboxStatus", req, ms, reply); if rc != 0 { return rc; } return observe(reply, s);
    }
    var config = str(""); field(config, 10, metadata(p)); field(config, 18, p.name);
    field(config, 26, str("/var/log/pods/", p.space, "_", p.name, "_", p.uid));
    // Linux security_context.namespace_options with POD for network, PID and IPC.
    field(config, 66, "\x12\x02\x0a\x00"); field(req, 10, config);
    let rc = exchange(fd, "RunPodSandbox", req, ms, reply); if rc != 0 { return rc; }
    var id = str(""); if !payload(reply, id) || id.len > 128 || !valid(id) { return 3; }
    s = State { p, id, false, false }; return 0;
}
fn cleanup(fd: i64, ms: i64, s: State&) -> i64 {
    if fd <= 0 { return 1; } defer net::close(fd); if ms < 1 || ms > 60000 { return 1; }
    if s.id.len == 0 { return 0; } var req = str(""); field(req, 10, s.id); var reply = str("");
    let rc = exchange(fd, if s.stopped { "RemovePodSandbox" } else { "StopPodSandbox" }, req, ms, reply);
    if rc != 0 { return rc; } if reply.len != 0 { return 3; }
    if s.stopped { s = State { .. }; } else { s.stopped = true; s.ready = false; } return 0;
}
