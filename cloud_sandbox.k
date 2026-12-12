namespace cloud_sandbox;
import std;
import net;
import .internal.sb_rpc;
import .internal.sb_pb;
import .internal.sb_ip;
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
    field(req, 10, pod_config(p));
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

fn pod_config(p: const Pod&) -> u8[>..] {
    var config = str(""); field(config, 10, metadata(p)); field(config, 18, p.name);
    field(config, 26, str("/var/log/pods/", p.space, "_", p.name, "_", p.uid));
    // Linux security_context.namespace_options with POD for network, PID and IPC.
    field(config, 66, "\x12\x02\x0a\x00"); return config;
}
struct Container { sandbox: u8[..128] = "", id: u8[..128] = "", name: u8[..63] = "", phase: i64 = 0, exit_code: i64 = -1, }
// Local phases: 0 absent, 1 created, 2 running, 3 exited, 4 stopped.
fn create_container(fd: i64, s: const State&, name: const u8[:], image: const u8[:], command: const u8[:][:], ms: i64, c: Container&) -> i64 {
    if fd <= 0 { return 1; } defer net::close(fd);
    if !s.ready || s.stopped || s.id.len == 0 || c.id.len != 0 || ms < 1 || ms > 60000 || name.len > 63 || !valid(name) || image.len == 0 || image.len > 512 || command.len > 64 { return 1; }
    for ch in image { if ch <= 32 || ch >= 127 { return 1; } }
    var m = str(""); field(m, 10, name); var spec = str(""); field(spec, 10, image);
    var config = str(""); field(config, 10, m); field(config, 18, spec);
    for i in command.len { let arg = command[i]; if (i == 0 && arg.len == 0) || arg.len > 4096 || contains(arg, 0) || config.len + arg.len > 12000 { return 1; } field(config, 26, arg); }
    field(config, 90, str(name, ".log")); field(config, 122, "");
    var req = str(""); field(req, 10, s.id); field(req, 18, config); field(req, 26, pod_config(s.pod));
    var reply = str(""); let rc = exchange(fd, "CreateContainer", req, ms, reply); if rc != 0 { return rc; }
    var id = str(""); if !payload(reply, id) || id.len > 128 || !valid(id) { return 3; }
    c = Container { s.id, id, name, 1, -1 }; return 0;
}
fn observe_container(raw: const u8[:], c: Container&) -> i64 {
    if c.id.len == 0 || c.phase < 1 || c.phase > 3 || raw.len > 65530 { return 1; }
    var msg = str(""); if !payload(raw, msg) { return 3; }
    var fs: sb_pb::Field[>..] = []; var pos = 0; if sb_pb::parse_message(msg, 0, fs, pos) != 0 { return 3; }
    var id = false; var meta = false; var state = false; var code = false; var phase = 1; var exit_code = 0;
    for f in fs {
        if f.number == 1 { if id || f.wire != 2 || msg[f.payload..f.stop] != c.id[..] { return 3; } id = true; }
        if f.number == 2 {
            if meta || f.wire != 2 || !container_meta(msg[f.payload..f.stop], c.name) { return 3; } meta = true;
        }
        if f.number == 3 { if state || f.wire != 0 || f.bits > 2 { return 3; } state = true; phase = 1 + (f.bits as i64); }
        if f.number == 7 { if code || f.wire != 0 || f.bits > 2147483647 { return 3; } code = true; exit_code = f.bits as i64; }
    }
    if !id || !meta || phase < c.phase || (phase != 3 && exit_code != 0) || (c.phase == 3 && c.exit_code != exit_code) { return 3; }
    c.phase = phase; c.exit_code = if phase == 3 { exit_code } else { -1 }; return 0;
}
fn control(fd: i64, method: const u8[:], ms: i64, c: Container&) -> i64 {
    if fd <= 0 { return 1; } defer net::close(fd);
    if ms < 1 || ms > 60000 || c.id.len == 0 || c.phase < 1 || c.phase > 4 { return 1; }
    let start = method == "StartContainer"; let query = method == "ContainerStatus"; let stop = method == "StopContainer"; let remove = method == "RemoveContainer";
    if !(start || query || stop || remove) || (start && c.phase != 1) || (query && c.phase == 4) || (stop && c.phase > 2) || (remove && c.phase < 3) { return 1; }
    var req = str(""); field(req, 10, c.id); var reply = str(""); let rc = exchange(fd, method, req, ms, reply); if rc != 0 { return rc; }
    if query { return observe_container(reply, c); }
    if reply.len != 0 { return 3; }
    if start { c.phase = 2; } else if stop { c.phase = 4; } else { c = Container { .. }; } return 0;
}

fn container_meta(data: const u8[:], name: const u8[:]) -> bool {
    var fs: sb_pb::Field[>..] = []; var pos = 0; if sb_pb::parse_message(data, 0, fs, pos) != 0 { return false; }
    var seen = false; var attempt = false;
    for f in fs {
        if f.number == 1 { if seen || f.wire != 2 || data[f.payload..f.stop] != name { return false; } seen = true; }
        if f.number == 2 { if attempt || f.wire != 0 || f.bits != 0 { return false; } attempt = true; }
    }
    return seen;
}

// The primary IP is always present on success. A second address must be
// from the other family. Raw bytes are retained for comparison with DNS.
struct Address { text: u8[..45] = "", bytes: u8[16] = [0; 16], size: i64 = 0 }
struct Network { primary: Address = Address { .. }, secondary: Address = Address { .. } }
fn parse_address(text: const u8[:], out: Address&) -> bool {
    if text.len == 0 || text.len > 45 { return false; }
    var parsed = Address { .. };
    let n = sb_ip::parse(text, parsed.bytes);
    if n == 0 { return false; }
    if n == 4 {
        let first = parsed.bytes[0]; if first == 0 || first == 127 || first >= 224 { return false; }
    } else {
        if parsed.bytes[0] == 255 { return false; }
        var zero = true; for j in 15 { if parsed.bytes[j] != 0 { zero = false; } }
        if zero && parsed.bytes[15] <= 1 { return false; }
        if sb_ip::contains_ip("::ffff:0:0/96", text) { return false; }
    }
    parsed.text = text; parsed.size = n; out = parsed; return true;
}
fn network_reply(raw: const u8[:], s: const State&, out: Network&) -> i64 {
    var checked = s;
    let rc = observe(raw, checked);
    if rc != 0 { return rc; }
    if !checked.ready { return 3; }
    var status = str(""); if !payload(raw, status) { return 3; }
    var fields: sb_pb::Field[>..] = []; var pos = 0;
    if sb_pb::parse_message(status, 0, fields, pos) != 0 { return 3; }
    var found = false; var candidate = Network { .. };
    for f in fields {
        if f.number != 5 { continue; }
        if found || f.wire != 2 { return 3; } found = true;
        let data = status[f.payload..f.stop]; var ips: sb_pb::Field[>..] = []; pos = 0;
        if sb_pb::parse_message(data, 0, ips, pos) != 0 { return 3; }
        for ip in ips {
            if ip.number == 1 {
                if ip.wire != 2 || candidate.primary.size != 0 || !parse_address(data[ip.payload..ip.stop], candidate.primary) { return 3; }
            }
            if ip.number == 2 {
                var text = str("");
                if ip.wire != 2 || candidate.secondary.size != 0 || !payload(data[ip.payload..ip.stop], text) || !parse_address(text, candidate.secondary) { return 3; }
            }
        }
    }
    if candidate.primary.size == 0 || candidate.primary.size == candidate.secondary.size { return 3; }
    out = candidate; return 0;
}
fn network_status(fd: i64, s: const State&, ms: i64, out: Network&) -> i64 {
    if fd <= 0 { return 1; } defer net::close(fd);
    if s.id.len == 0 || s.stopped || ms < 1 || ms > 60000 { return 1; }
    var req = str(""); field(req, 10, s.id); var reply = str("");
    let rc = exchange(fd, "PodSandboxStatus", req, ms, reply);
    if rc != 0 { return rc; }
    return network_reply(reply, s, out);
}
