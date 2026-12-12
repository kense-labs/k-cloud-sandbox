namespace cloud_sandbox;
import std;
import json;
import net;
import .internal.sb_rpc;
import .internal.sb_pb;
import .internal.sb_ip;
import .internal.sb_reference;
import .internal.sb_hash;
struct Pod { name: u8[..63] = "", uid: u8[..128] = "", space: u8[..63] = "", attempt: i64 = 0, binding: u8[..64] = "", grouped: bool = false, }
struct State { pod: Pod = Pod { .. }, id: u8[..128] = "", ready: bool = false, stopped: bool = false, }
fn sandbox_diagnostic(rc: i64) -> const u8[:] {
    if rc == 0 { return "ok"; } if rc == 1 { return "invalid transition or metadata"; } if rc == 2 { return "RPC outcome unknown, reconcile"; } if rc == 3 { return "invalid runtime reply"; } if rc == 5 { return "workload identity conflict"; } return "runtime refused";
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
        if p.grouped != s.pod.grouped || p.binding[..] != s.pod.binding[..] || metadata(p) != metadata(s.pod) { return 1; } field(req, 10, s.id);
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

fn group_path(p: const Pod&) -> u8[>..] {
    if !p.grouped || !valid(p.uid) { return str(""); }
    return str("/kubepods/besteffort/pod", p.uid);
}
fn pod_config(p: const Pod&) -> u8[>..] {
    var config = str(""); field(config, 10, metadata(p)); field(config, 18, p.name);
    field(config, 26, str("/var/log/pods/", p.space, "_", p.name, "_", p.uid));
    annotate(config, 58, p.binding);
    // Linux security_context.namespace_options with POD for network, PID and IPC.
    var linux = str("");
    if p.grouped { field(linux, 10, group_path(p)); }
    linux.append("\x12\x02\x0a\x00");
    field(config, 66, linux); return config;
}
struct Container { sandbox: u8[..128] = "", id: u8[..128] = "", name: u8[..63] = "", phase: i64 = 0, exit_code: i64 = -1, }
// Local phases: 0 absent, 1 created, 2 running, 3 exited, 4 stopped.
fn create_container(fd: i64, s: const State&, name: const u8[:], image: const u8[:], command: const u8[:][:], ms: i64, c: Container&) -> i64 {
    if fd <= 0 { return 1; } defer net::close(fd);
    if (s.pod.grouped && !valid(s.pod.uid)) || !s.ready || s.stopped || s.id.len == 0 || c.id.len != 0 || ms < 1 || ms > 60000 || name.len > 63 || !valid(name) || image.len == 0 || image.len > 512 || command.len > 64 { return 1; }
    for ch in image { if ch <= 32 || ch >= 127 { return 1; } }
    var m = str(""); field(m, 10, name); var spec = str(""); field(spec, 10, image);
    var config = str(""); field(config, 10, m); field(config, 18, spec);
    for i in command.len { let arg = command[i]; if (i == 0 && arg.len == 0) || arg.len > 4096 || contains(arg, 0) || config.len + arg.len > 12000 { return 1; } field(config, 26, arg); }
    annotate(config, 82, s.pod.binding);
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

// 0 unknown, 1 absent, 2 pulled (await matching status), 3 ready, 4 removal pending.
struct Image { name: u8[..512] = "", id: u8[..512] = "", size: u64 = 0, phase: i64 = 0, pinned: bool = false }
fn image_id(text: const u8[:]) -> bool {
    if text.len == 0 || text.len > 512 { return false; }
    for ch in text { if ch <= 32 || ch >= 127 { return false; } }
    return true;
}
fn image_allowed(method: const u8[:], name: const u8[:], s: const Image&) -> bool {
    var key = str(""); var parts = sb_reference::Parts { .. };
    if sb_reference::parse_reference(name, false, key, parts) != 0 || s.phase < 0 || s.phase > 4 { return false; }
    if s.phase == 0 { return s.name.len == 0 && s.id.len == 0 && s.size == 0 && !s.pinned && method == "ImageStatus"; }
    if name != s.name[..] || (s.phase < 3 && (s.pinned || s.size != 0)) || (s.phase >= 3 && s.size == 0) { return false; }
    if s.phase == 1 { if s.id.len != 0 { return false; } } else if !image_id(s.id) { return false; }
    return method == "ImageStatus" || (method == "PullImage" && s.phase == 1) || (method == "RemoveImage" && s.phase == 3 && !s.pinned);
}
fn image_reply(method: const u8[:], name: const u8[:], raw: const u8[:], s: Image&) -> i64 {
    if !image_allowed(method, name, s) || raw.len > 65530 { return 1; }
    if method == "RemoveImage" {
        if raw.len != 0 { return 3; }
        s.phase = 4; return 0;
    }
    if method == "PullImage" {
        var id = str(""); if !payload(raw, id) || !image_id(id) { return 3; }
        s.id = id; s.phase = 2; return 0;
    }
    var fs: sb_pb::Field[>..] = []; var pos = 0;
    if sb_pb::parse_message(raw, 0, fs, pos) != 0 { return 3; }
    var candidate = Image { name: name, phase: 1, .. };
    var normalized = str(""); var parts = sb_reference::Parts { .. };
    if sb_reference::parse_reference(name, false, normalized, parts) != 0 { return 1; }
    for f in fs {
        if f.number != 1 { continue; }
        if f.wire != 2 || candidate.phase != 1 || s.phase == 4 { return 3; }
        let body = raw[f.payload..f.stop]; var inner: sb_pb::Field[>..] = [];
        if sb_pb::parse_message(body, 0, inner, pos) != 0 { return 3; }
        var matched = false; var pin = false;
        for p in inner {
            let data = body[p.payload..p.stop];
            if p.number == 1 {
                if p.wire != 2 || candidate.id.len != 0 || !image_id(data) { return 3; }
                candidate.id = data;
            } else if p.number == 2 || p.number == 3 {
                var actual = str(""); var parsed = sb_reference::Parts { .. };
                if p.wire != 2 || sb_reference::parse_reference(data, p.number == 2, actual, parsed) != 0 || (p.number == 3) != (parsed.digest_start != 0) { return 3; }
                if actual == normalized { matched = true; }
            } else if p.number == 4 {
                if p.wire != 0 || candidate.size != 0 || p.bits == 0 { return 3; }
                candidate.size = p.bits;
            } else if p.number == 8 {
                if p.wire != 0 || pin || p.bits > 1 { return 3; }
                pin = true; candidate.pinned = p.bits == 1;
            }
        }
        if !matched || candidate.id.len == 0 || candidate.size == 0 { return 3; }
        if s.phase == 2 && candidate.id[..] != s.id[..] { return 3; }
        candidate.phase = 3;
    }
    if candidate.phase == 1 && s.phase == 2 { return 3; }
    s = candidate; return 0;
}
fn image_rpc(fd: i64, method: const u8[:], name: const u8[:], ms: i64, s: Image&) -> i64 {
    if fd <= 0 { return 1; } defer net::close(fd);
    if ms < 1 || ms > 60000 || !image_allowed(method, name, s) { return 1; }
    var spec = str(""); field(spec, 10, name); var req = str(""); field(req, 10, spec);
    var reply = str(""); var status = -1;
    let rc = sb_rpc::unary(fd, str("/runtime.v1.ImageService/", method), req, 65530, ms, reply, status);
    if status > 0 { return 4; }
    if rc != 0 || status != 0 { return 2; }
    return image_reply(method, name, reply, s);
}

// Poll first on every invocation, including after an ambiguous pull.
// Preserve the last confirmed phase if a later RPC fails.
fn ensure_image(socket: const u8[:], name: const u8[:], ms: i64, s: Image&) -> i64 {
    if socket.len < 2 || socket.len > 103 || socket[0] != 47 || contains(socket, 0) || ms < 1 || ms > 60000 || s.phase == 4 || !image_allowed("ImageStatus", name, s) { return 1; }
    for step in 3 {
        let fd = net::connect_unix(socket); if fd <= 0 { return 2; }
        let method = if step == 1 { "PullImage" } else { "ImageStatus" };
        let rc = image_rpc(fd, method, name, ms, s);
        if rc != 0 { return rc; }
        if s.phase == 3 { return 0; }
    }
    return 3;
}

// An immutable, single-container intent. The caller serializes work per UID.
struct Instance { sandbox: State = State { .. }, worker: Container = Container { .. }, image_id: u8[..512] = "" }
fn annotate(config: u8[>..]&, tag: u8, binding: const u8[:]) {
    if binding.len == 0 { return; }
    var pair = str(""); field(pair, 10, "kense.io/intent"); field(pair, 18, binding);
    field(config, tag, pair);
}
fn intent(p: const Pod&, name: const u8[:], image: const u8[:], command: const u8[:][:], out: Pod&) -> bool {
    if !valid(p.name) || !valid(p.uid) || !valid(p.space) || p.attempt < 0 || p.attempt > 4294967295 || !valid(name) || name.len > 63 || command.len > 64 { return false; }
    var normalized = str(""); var parts = sb_reference::Parts { .. };
    if sb_reference::parse_reference(image, false, normalized, parts) != 0 { return false; }
    var data = metadata(p); field(data, 42, name); field(data, 50, image);
    for i in command.len {
        let arg = command[i];
        if (i == 0 && arg.len == 0) || arg.len > 4096 || contains(arg, 0) { return false; }
        field(data, 58, arg);
        if data.len > 12000 { return false; }
    }
    if p.grouped { field(data, 66, group_path(p)); }
    let key = sb_hash::sha256_hex(data);
    if p.binding.len > 0 && p.binding[..] != key[..] { return false; }
    out = p; out.binding = key; return true;
}
fn binding_matches(raw: const u8[:], fields: const sb_pb::Field[:], number: i64, key: const u8[:]) -> bool {
    var matched = false;
    for f in fields {
        if f.number != number { continue; }
        if f.wire != 2 { return false; }
        let entry = raw[f.payload..f.stop]; var pair: sb_pb::Field[>..] = []; var off = 0;
        if sb_pb::parse_message(entry, 0, pair, off) != 0 { return false; }
        var named = false; var special = false; var value = false; var equal = false;
        for part in pair {
            if part.number == 1 {
                if named || part.wire != 2 { return false; }
                named = true; special = entry[part.payload..part.stop] == "kense.io/intent";
            }
            if part.number == 2 {
                if value || part.wire != 2 { return false; }
                value = true; equal = entry[part.payload..part.stop] == key;
            }
        }
        if !named { return false; }
        if special { if matched || !equal { return false; } matched = true; }
    }
    return matched;
}
// Decode one sandbox, distinguishing unrelated UIDs from an ambiguous owner.
fn listed_pod(raw: const u8[:], p: const Pod&, found: State&, ids: u8[..128][>..]&) -> i64 {
    var fs: sb_pb::Field[>..] = []; var pos = 0;
    if sb_pb::parse_message(raw, 0, fs, pos) != 0 { return 3; }
    var id = str(""); var meta = str(""); var state = false; var ready = true; var time = false;
    for f in fs {
        let data = raw[f.payload..f.stop];
        if f.number == 1 { if id.len > 0 || f.wire != 2 || data.len == 0 { return 3; } id.append(data); }
        if f.number == 2 { if meta.len > 0 || f.wire != 2 || data.len == 0 { return 3; } meta.append(data); }
        if f.number == 3 { if state || f.wire != 0 || f.bits > 1 { return 3; } state = true; ready = f.bits == 0; }
        if f.number == 4 { if time || f.wire != 0 || f.bits == 0 || f.bits > 9223372036854775807 { return 3; } time = true; }
    }
    if !time || id.len == 0 || meta.len == 0 { return 3; }
    var parts: sb_pb::Field[>..] = [];
    if sb_pb::parse_message(meta, 0, parts, pos) != 0 { return 3; }
    var uid = str("");
    for part in parts { if part.number == 2 {
        if uid.len > 0 || part.wire != 2 || part.payload == part.stop { return 3; }
        uid.append(meta[part.payload..part.stop]);
    } }
    if uid.len == 0 || id.len > 128 || ids.len >= 256 { return 3; }
    for prev in ids { if prev[..] == id[..] { return 5; } }
    ids.push(id);
    if uid[..] != p.uid[..] { return 0; }
    if found.id.len != 0 || !matches(meta, p) || !binding_matches(raw, fs, 6, p.binding) { return 5; }
    if id.len > 128 || !valid(id) { return 3; }
    found = State { p, id, ready, false }; return 0;
}
fn pod_list(raw: const u8[:], p: const Pod&, out: State&) -> i64 {
    if raw.len > 65530 || p.binding.len != 64 || !valid(p.uid) { return 1; }
    var fs: sb_pb::Field[>..] = []; var pos = 0;
    if sb_pb::parse_message(raw, 0, fs, pos) != 0 { return 3; }
    var found = State { .. }; var ids: u8[..128][>..] = [];
    for f in fs {
        if f.number != 1 { continue; }
        if f.wire != 2 { return 3; }
        let body = raw[f.payload..f.stop];
        let rc = listed_pod(body, p, found, ids); if rc != 0 { return rc; }
    }
    out = found; return 0;
}
fn worker_list(raw: const u8[:], s: const State&, name: const u8[:], image: const u8[:], out: Instance&) -> i64 {
    if raw.len > 65530 || !valid(s.id) || s.pod.binding.len != 64 || !valid(name) || name.len > 63 { return 1; }
    var fs: sb_pb::Field[>..] = []; var pos = 0;
    if sb_pb::parse_message(raw, 0, fs, pos) != 0 { return 3; }
    var next = Instance { sandbox: s, .. };
    for f in fs {
        if f.number != 1 { continue; }
        if f.wire != 2 { return 3; }
        if next.worker.id.len != 0 { return 5; }
        let body = raw[f.payload..f.stop]; var parts: sb_pb::Field[>..] = [];
        if sb_pb::parse_message(body, 0, parts, pos) != 0 { return 3; }
        var seen = [false; 11]; var phase = 1;
        for part in parts {
            let i = part.number;
            if i > 10 || i == 8 || i == 9 { continue; }
            if seen[i] { return 3; } seen[i] = true;
            let data = body[part.payload..part.stop];
            if i == 6 || i == 7 {
                if part.wire != 0 { return 3; }
                if i == 6 { if part.bits > 2 { return 3; } phase = 1 + (part.bits as i64); }
                else if part.bits == 0 || part.bits > 9223372036854775807 { return 3; }
                continue;
            }
            if part.wire != 2 { return 3; }
            if i == 1 { if !valid(data) || data.len > 128 { return 3; } next.worker.id = data; }
            if i == 2 && data != s.id[..] { return 5; }
            if i == 3 && !container_meta(data, name) { return 5; }
            if i == 4 { var spec = str(""); if !payload(data, spec) || spec[..] != image { return 5; } }
            if i == 10 { if !image_id(data) { return 3; } next.image_id = data; }
        }
        if !seen[1] || !seen[2] || !seen[3] || !seen[4] || !seen[7] || !seen[10] { return 3; }
        if !binding_matches(body, parts, 9, s.pod.binding) { return 5; }
        next.worker.name = name; next.worker.sandbox = s.id; next.worker.phase = phase;
    }
    out = next; return 0;
}

fn list_rpc(socket: const u8[:], method: const u8[:], req: const u8[:], ms: i64, out: u8[>..]&) -> i64 {
    let fd = net::connect_unix(socket); if fd <= 0 { return 2; } defer net::close(fd);
    return exchange(fd, method, req, ms, out);
}
fn discover(socket: const u8[:], p: const Pod&, name: const u8[:], image: const u8[:], ms: i64, out: Instance&) -> i64 {
    var reply = str(""); var s = State { .. }; var next = Instance { .. };
    let status = inventory(socket, p, ms, s, reply); if status != 0 { return status; }
    if s.id.len > 0 {
        let d = worker_list(reply, s, name, image, next); if d != 0 { return d; }
        if next.worker.phase == 3 {
            // The list has no exit code. Require a matching terminal status.
            next.worker.phase = 2;
            let fd = net::connect_unix(socket); if fd <= 0 { return 2; }
            let rc = control(fd, "ContainerStatus", ms, next.worker);
            if rc != 0 { return rc; }
            if next.worker.phase != 3 { return 3; }
        }
    }
    out = next; return 0;
}
// Rebuild from CRI at every step. Never replay a mutation from cached output.
fn reconcile(socket: const u8[:], pod: const Pod&, name: const u8[:], image: const u8[:], command: const u8[:][:], wanted: bool, ms: i64, out: Instance&) -> i64 {
    var p = Pod { .. }; if !intent(pod, name, image, command, p) { return 1; }
    var current = Instance { .. };
    let rc = discover(socket, p, name, image, ms, current); if rc != 0 { return rc; }
    let present = current.sandbox.id.len != 0;
    if (!wanted && !present) || (wanted && present && (!current.sandbox.ready || current.worker.phase >= 2)) { out = current; return 0; }
    let status = apply_step(socket, p, name, image, command, wanted, ms, current);
    if status != 0 { return status; }
    var observed = Instance { .. };
    let check = discover(socket, p, name, image, ms, observed); if check != 0 { return check; }
    if current.sandbox.id[..] != observed.sandbox.id[..] || current.worker.id[..] != observed.worker.id[..] { return 5; }
    out = observed; return 0;
}

// Reject all unhandled Pod fields and duplicate keys instead of silently
// dropping intent. This entry point operates on preloaded images only.
struct Manifest { pod: Pod = Pod { .. }, name: u8[..63] = "", image: u8[..512] = "", argv: u8[..12000] = "" }
fn exact_keys(n: json::Node?, keys: const u8[:][:]) -> bool {
    if keys.len > 62 { return false; }
    guard n else { return false; }
    match n.val { Obj => {}, _ => { return false; }, }
    var seen = 0; var child = n.first;
    while child {
        var known = false;
        for i in keys.len {
            if child.key == keys[i] {
                if (seen & (1 << i)) != 0 { return false; }
                seen |= 1 << i; known = true; break;
            }
        }
        if !known { return false; }
        child .= child.next;
    }
    return seen == (1 << keys.len) - 1;
}
struct Plan { pod: Pod = Pod { .. }, count: i64 = 0, specs: Manifest[8] = [default<Manifest>(); 8] }
struct Workload { sandbox: State = State { .. }, count: i64 = 0, items: Instance[8] = [default<Instance>(); 8] }
fn parse_pod(body: const u8[:], out: Manifest&) -> bool {
    var plan = Plan { .. };
    if !parse_plan(body, plan) || plan.count != 1 { return false; }
    out = plan.specs[0]; return true;
}
fn parse_plan(body: const u8[:], out: Plan&, grouped: bool = false) -> bool {
    if body.len == 0 || body.len > 32768 { return false; }
    var nodes: json::Node[>..] = []; var decoded = str("");
    let root, err = json::parse(body, nodes, decoded);
    if err.len > 0 || !exact_keys(root, ["apiVersion", "kind", "metadata", "spec"]) { return false; }
    let version, v = json::as_string(json::member(root, "apiVersion"));
    let kind, k = json::as_string(json::member(root, "kind"));
    let meta = json::member(root, "metadata"); let spec = json::member(root, "spec");
    if !v || !k || version != "v1" || kind != "Pod" || !exact_keys(meta, ["namespace", "name", "uid"]) || !exact_keys(spec, ["restartPolicy", "containers"]) { return false; }
    let ns, a = json::as_string(json::member(meta, "namespace"));
    let pod, b = json::as_string(json::member(meta, "name"));
    let uid, c = json::as_string(json::member(meta, "uid"));
    let policy, d = json::as_string(json::member(spec, "restartPolicy"));
    if !a || !b || !c || !d || ns.len > 63 || pod.len > 63 || uid.len > 128 || policy != "Never" { return false; }
    let list = json::member(spec, "containers"); guard list else { return false; }
    match list.val { Arr => {}, _ => { return false; }, }
    let base = Pod { pod, uid, ns, 0, "", grouped };
    var plan = Plan { pod: base, .. };
    var keys = str("kense.io/pod/v1");
    var child = list.first;
    while child {
        if plan.count >= 8 { return false; }
        var spec_item = Manifest { .. };
        if !parse_spec(child, base, spec_item) { return false; }
        for j in plan.count { if plan.specs[j].name[..] == spec_item.name[..] { return false; } }
        keys.append(spec_item.pod.binding);
        plan.specs[plan.count] = spec_item; plan.count += 1; child .= child.next;
    }
    if plan.count == 0 { return false; }
    if plan.count == 1 { plan.pod.binding = plan.specs[0].pod.binding; }
    else { plan.pod.binding = sb_hash::sha256_hex(keys); }
    out = plan; return true;
}
fn parse_spec(one: json::Node&, base: const Pod&, out: Manifest&) -> bool {
    if !exact_keys(one, ["name", "image", "imagePullPolicy", "command"]) { return false; }
    let name, e = json::as_string(json::member(one, "name"));
    let image, f = json::as_string(json::member(one, "image"));
    let pull, g = json::as_string(json::member(one, "imagePullPolicy"));
    if !e || !f || !g || pull != "Never" || name.len > 63 || image.len > 512 { return false; }
    let command = json::member(one, "command"); guard command else { return false; }
    match command.val { Arr => {}, _ => { return false; }, }
    var arg = command.first; var argv = str(""); var count = 0;
    while arg {
        let text, ok = json::as_string(arg);
        if !ok || contains(text, 0) || count >= 64 || (count == 0 && text.len == 0) { return false; }
        if count > 0 { argv.push(0); }
        argv.append(text); count += 1; arg .= arg.next;
    }
    if count == 0 || argv.len > 12000 { return false; }
    var bound = Pod { .. };
    let args = split(argv, 0);
    if args.len != count || !intent(base, name, image, args, bound) { return false; }
    out = Manifest { bound, name, image, argv }; return true;
}
fn reconcile_pod(socket: const u8[:], body: const u8[:], wanted: bool, ms: i64, out: Instance&) -> i64 {
    var spec = Manifest { .. }; if !parse_pod(body, spec) { return 1; }
    let command = split(spec.argv, 0);
    return reconcile(socket, spec.pod, spec.name, spec.image, command, wanted, ms, out);
}

fn apply_step(socket: const u8[:], p: const Pod&, name: const u8[:], image: const u8[:], command: const u8[:][:], wanted: bool, ms: i64, current: Instance&) -> i64 {
    let present = current.sandbox.id.len != 0;
    let fd = net::connect_unix(socket); if fd <= 0 { return 2; }
    var status = 0;
    if wanted {
        if !present { status = launch_isolated(fd, p, ms, current.sandbox); }
        else if current.worker.phase == 0 { status = create_container(fd, current.sandbox, name, image, command, ms, current.worker); }
        else { status = control(fd, "StartContainer", ms, current.worker); }
    } else if current.worker.phase > 0 {
        let created = current.worker.phase == 1;
        let op = if current.worker.phase == 3 { "RemoveContainer" } else { "StopContainer" };
        status = control(fd, op, ms, current.worker);
        // A never-started container can remain CREATED after a successful stop.
        if status == 0 && created {
            let remove = net::connect_unix(socket); if remove <= 0 { return 2; }
            status = control(remove, "RemoveContainer", ms, current.worker);
        }
    } else {
        status = cleanup(fd, ms, current.sandbox);
        if status == 0 {
            let remove = net::connect_unix(socket); if remove <= 0 { return 2; }
            status = cleanup(remove, ms, current.sandbox);
        }
    }
    return status;
}

fn inventory(socket: const u8[:], p: const Pod&, ms: i64, s: State&, reply: u8[>..]&) -> i64 {
    if socket.len < 2 || socket.len > 103 || socket[0] != 47 || contains(socket, 0) || p.binding.len != 64 || ms < 1 || ms > 60000 { return 1; }
    reply.clear();
    let a = list_rpc(socket, "ListPodSandbox", "", ms, reply); if a != 0 { return a; }
    let b = pod_list(reply, p, s); if b != 0 { return b; }
    if s.id.len > 0 {
        var filter = str(""); field(filter, 26, s.id); var req = str(""); field(req, 10, filter);
        reply.clear();
        let c = list_rpc(socket, "ListContainers", req, ms, reply); if c != 0 { return c; }
    }
    return 0;
}

// CRI list order is unspecified. Validate every row before choosing any action.
fn workload_list(raw: const u8[:], s: const State&, plan: const Plan&, out: Workload&) -> i64 {
    if raw.len > 65530 || plan.count < 1 || plan.count > 8 || !valid(s.id) || s.pod.binding.len != 64 { return 1; }
    if s.pod.grouped != plan.pod.grouped || metadata(s.pod) != metadata(plan.pod) || s.pod.binding[..] != plan.pod.binding[..] { return 5; }
    var fields: sb_pb::Field[>..] = []; var pos = 0;
    if sb_pb::parse_message(raw, 0, fields, pos) != 0 { return 3; }
    var result = Workload { sandbox: s, count: plan.count, .. };
    for i in plan.count { result.items[i].sandbox = s; }
    for f in fields {
        if f.number != 1 { continue; }
        if f.wire != 2 { return 3; }
        var match_index = -1; var row = Instance { .. };
        for i in plan.count {
            let rc = worker_list(raw[f.start..f.stop], s, plan.specs[i].name, plan.specs[i].image, row);
            if rc == 0 { match_index = i; break; }
            if rc != 5 { return rc; }
        }
        if match_index < 0 || result.items[match_index].worker.id.len > 0 { return 5; }
        for j in plan.count {
            if result.items[j].worker.id[..] == row.worker.id[..] { return 5; }
        }
        result.items[match_index] = row;
    }
    out = result; return 0;
}
fn inspect_plan(socket: const u8[:], plan: const Plan&, ms: i64, out: Workload&) -> i64 {
    if plan.count < 1 || plan.count > 8 { return 1; }
    var reply = str(""); var s = State { .. };
    let rc = inventory(socket, plan.pod, ms, s, reply); if rc != 0 { return rc; }
    var next = Workload { count: plan.count, .. };
    if s.id.len > 0 {
        let parsed = workload_list(reply, s, plan, next); if parsed != 0 { return parsed; }
        for i in plan.count {
            if next.items[i].worker.phase != 3 { continue; }
            next.items[i].worker.phase = 2;
            let fd = net::connect_unix(socket); if fd <= 0 { return 2; }
            let code = control(fd, "ContainerStatus", ms, next.items[i].worker);
            if code != 0 { return code; }
            if next.items[i].worker.phase != 3 { return 3; }
        }
    }
    out = next; return 0;
}
// -1 means no action. The count sentinel selects the sandbox alone.
fn select_step(state: const Workload&, wanted: bool) -> i64 {
    if state.count < 1 || state.count > 8 { return -1; }
    if state.sandbox.id.len == 0 { return if wanted { state.count } else { -1 }; }
    if wanted && !state.sandbox.ready { return -1; }
    for j in state.count {
        let i = if wanted { j } else { state.count - j - 1 };
        let phase = state.items[i].worker.phase;
        if (wanted && phase < 2) || (!wanted && phase > 0) { return i; }
    }
    return if wanted { -1 } else { state.count };
}
fn reconcile_workload(socket: const u8[:], body: const u8[:], wanted: bool, ms: i64, out: Workload&, grouped: bool = false) -> i64 {
    var plan = Plan { .. }; if !parse_plan(body, plan, grouped) { return 1; }
    var current = Workload { .. };
    let rc = inspect_plan(socket, plan, ms, current); if rc != 0 { return rc; }
    let slot = select_step(current, wanted);
    if slot < 0 { out = current; return 0; }
    let index = if slot == plan.count { 0 } else { slot };
    let cmd = split(plan.specs[index].argv, 0);
    var change = current.items[index];
    let status = apply_step(socket, plan.pod, plan.specs[index].name, plan.specs[index].image, cmd, wanted, ms, change);
    if status != 0 { return status; }
    var observed = Workload { .. };
    let check = inspect_plan(socket, plan, ms, observed); if check != 0 { return check; }
    if change.sandbox.id[..] != observed.sandbox.id[..] { return 5; }
    for i in plan.count {
        let expected = if i == index { change.worker.id[..] } else { current.items[i].worker.id[..] };
        if observed.items[i].worker.id[..] != expected { return 5; }
    }
    out = observed; return 0;
}
