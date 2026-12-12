import std;
import cloud_sandbox from "..";
fn law(index: i64, expected: bool, actual: bool, post: bool) {
    print(index, " ", if expected { 1 } else { 0 }, " ", if actual { 1 } else { 0 }, " ", if post { 1 } else { 0 });
}
fn main() { var k = 0;
    let image_count = 576;
    let ids = ["\x0a\x01s", "\x0a\x01x", "", "\x0a\x01s\x0a\x01s"]; let flags = ["", "\x18\0", "\x18\x01", "\x18\x02", "\x18\0\x18\0"];
    let meta = ["\x12\x09\x0a\x01p\x12\x01u\x1a\x01n", "\x12\x09\x0a\x01p\x12\x01x\x1a\x01n", "\x12\x0b\x0a\x01p\x12\x01u\x1a\x01n\x20\x01", ""];
    for a in 4 { for b in 5 { for c in 4 { for d in 3 {
        let inner = str(ids[a], meta[c], flags[b]); var data = str("\x0a"); data.push(inner.len as u8); data.append(inner);
        let p = cloud_sandbox::Pod { "p", "u", "n", 0 }; var s = cloud_sandbox::State { p, "s", d == 1, d == 2 };
        let ok = cloud_sandbox::observe(data, s) == 0; let want = a == 0 && b < 3 && c == 0 && d < 2;
        law(k, want, ok, s.id[..] == "s" && s.pod.uid[..] == "u" && s.stopped == (d == 2) && s.ready == (if want { b < 2 } else { d == 1 })); k += 1;
    } } } } let stages = ["", "\x18\x01", "\x18\x02", "\x18\x03", "\x18\x02\x18\x02"];
    let owners = ["\x0a\x01x\x12\x03\x0a\x01w", "\x0a\x01y\x12\x03\x0a\x01w", "\x0a\x01x\x12\x03\x0a\x01z", "", "\x0a\x01x\x12\x05\x0a\x01w\x10\x01"];
    for a in 5 { for b in 5 { for d in 3 { for e in 2 {
        let inner = str(owners[b], stages[a], if e == 0 { "" } else { "\x38\x07" }); var data = str("\x0a"); data.push(inner.len as u8); data.append(inner);
        var c = cloud_sandbox::Container { "s", "x", "w", d + 1, if d == 2 { 7 } else { -1 } };
        let ok = cloud_sandbox::observe_container(data, c) == 0;
        let want = b == 0 && a < 3 && a >= d && (a == 2 || e == 0) && (d != 2 || e == 1);
        law(k, want, ok, c.id[..] == "x" && c.phase == (if want { a + 1 } else { d + 1 }) && c.exit_code == (if want && a == 2 { e * 7 } else if d == 2 { 7 } else { -1 })); k += 1;
    } } } }
    let primary = ["10.45.0.2", "fd00::2", "127.0.0.1", "::", "256.1.2.3", "10.045.0.2", "ff02::1", "", "::1", "::ffff:a00:2"];
    let other = ["", "\x12\x0b\x0a\x0910.45.0.3", "\x12\x09\x0a\x07fd00::3", "\x12\x03\x0a\x01x", "\x0a\x0910.45.0.4"];
    for i in 10 { for j in 5 { for mode in 6 {
        var net = str("\x0a"); net.push(primary[i].len as u8); net.append(primary[i]); net.append(other[j]);
        var packet = str(ids[if mode == 1 { 1 } else { 0 }], meta[if mode == 2 { 1 } else { 0 }], if mode == 3 { "\x18\x01" } else { "" }, "\x2a");
        packet.push(net.len as u8); packet.append(net); if mode == 4 { packet.append("\x2a\0"); }
        var msg = str("\x0a"); msg.push(packet.len as u8); msg.append(packet);
        let pod = cloud_sandbox::Pod { "p", "u", "n", 0 };
        let s = cloud_sandbox::State { pod, "s", true, mode == 5 };
        var out = cloud_sandbox::Network { .. }; out.primary.text = "old"; out.secondary.text = "prior";
        let ok = cloud_sandbox::network_reply(msg, s, out) == 0;
        let want = mode == 0 && ((i == 0 && (j == 0 || j == 2)) || (i == 1 && (j == 0 || j == 1)));
        var post = out.primary.text[..] == "old" && out.secondary.text[..] == "prior" && out.primary.size == 0 && out.secondary.size == 0;
        if want {
            let size = if i == 0 { 4 } else { 16 };
            post = out.primary.text[..] == primary[i] && out.primary.size == size && out.primary.bytes[size - 1] == 2 && out.secondary.size == (if j == 0 { 0 } else { 20 - size }) && out.secondary.text[..] == (if j == 0 { "" } else if j == 1 { "10.45.0.3" } else { "fd00::3" });
        }
        law(k, want, ok, post && s.id[..] == "s" && s.ready); k += 1;
    } } }
    for i in image_count { image_case(i); }
    for i in 256 { sandbox_case(i); } for i in 256 { worker_case(i); }
    for i in 128 { manifest_case(i); }
    for i in 1024 { group_case(i); }
    for i in 384 { step_case(i); }
    cgroup_cases();
}

fn image_case(i: i64) {
    let mode = i % 16; let op = (i / 16) % 3; let prior = (i / 48) % 6; let other = i >= 288;
    let name = if other { "app:2" } else { "app:1" };
    let methods = ["ImageStatus", "PullImage", "RemoveImage"];
    let phase = if prior == 5 { 3 } else { prior };
    var s = cloud_sandbox::Image { .. };
    if phase > 0 { s.name = "app:1"; s.phase = phase; }
    if phase >= 2 { s.id = "x"; }
    if phase >= 3 { s.size = 9; s.pinned = prior == 5; }
    let original = s;
    var raw = str("");
    if mode == 1 { raw.append("\x0a\x01x"); }
    if mode == 2 { raw.append("\x0a\x01x\x0a\x01y"); }
    if mode == 3 { raw.append("\x0a\x01\n"); }
    if mode >= 4 {
        var inner = str(if mode == 5 { "\x0a\x01y" } else { "\x0a\x01x" });
        if mode == 6 { inner.append("\x0a\x01x"); }
        if mode != 7 { inner.append(if mode == 8 { "\x12\x05app:2" } else { "\x12\x05app:1" }); }
        if mode != 9 { inner.append(if mode == 10 { "\x20\x00" } else { "\x20\x08" }); }
        if mode == 11 { inner.append("\x20\x08"); }
        if mode == 12 { inner.append("\x40\x01"); }
        if mode == 13 { inner.append("\x40\x02"); }
        raw.push(10); raw.push(inner.len as u8); raw.append(inner);
        if mode == 14 { raw.append("\x0a\0"); }
        if mode == 15 { raw.pop(); }
    }
    let found = (if other { mode == 8 } else { mode == 4 || mode == 12 || (mode == 5 && phase != 2) }) && phase != 4;
    let allowed = phase == 0 || !other;
    let want = allowed && (if op == 0 { found || (mode == 0 && phase != 2) } else if op == 1 { phase == 1 && mode == 1 } else { prior == 3 && mode == 0 });
    let ok = cloud_sandbox::image_reply(methods[op], name, raw, s) == 0;
    var post = s.name[..] == original.name[..] && s.id[..] == original.id[..] && s.phase == original.phase && s.size == original.size && s.pinned == original.pinned;
    if want {
        let expected = if op == 2 { 4 } else if op == 1 { 2 } else if found { 3 } else { 1 };
        post = s.name[..] == name && s.phase == expected && s.pinned == (mode == 12) && s.size == (if expected == 4 { 9 } else if expected == 3 { 8 } else { 0 });
        post = post && s.id[..] == (if expected == 1 { "" } else if mode == 5 { "y" } else { "x" });
    }
    law(690 + i, want, ok, post);
}

fn envelope(tag: u8, value: const u8[:], out: u8[>..]&) {
    out.push(tag); if value.len >= 128 { out.push(value.len as u8); out.push(1); } else { out.push(value.len as u8); } out.append(value);
}
fn stamp(tag: u8, key: const u8[:], out: u8[>..]&) {
    var entry = str("\x0a\x0fkense.io/intent"); envelope(18, key, entry); envelope(tag, entry, out);
}
fn sandbox_case(i: i64) {
    let mode = i % 16; let mark = (i / 16) % 4; let other = i / 64;
    let key = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    let p = cloud_sandbox::Pod { "p", "u", "n", 0, key };
    var raw = str(""); var body = str("\x0a\x01s");
    var meta = str("\x0a\x01p\x12\x01u\x1a\x01n");
    if mode == 2 { meta[2] = 120; }
    if mode == 3 { meta[8] = 120; }
    if mode == 4 { meta.append("\x20\x01"); }
    if mode == 5 { meta.append("\x12\x01u"); }
    if mode == 6 { meta[5] = 120; }
    if mode == 7 { body.append("\x0a\x01x"); }
    if mode == 8 { body.append("\x18\x02"); }
    if mode == 9 { body.append("\x18\0\x18\0"); }
    if mode == 1 { body.append("\x18\x01"); }
    if mode == 10 { body.append("\x20\0"); } else if mode != 11 { body.append("\x20\x01"); }
    envelope(18, meta, body);
    if mark != 1 { stamp(50, if mark == 2 { "wrong" } else { key }, body); }
    if mark == 3 { stamp(50, key, body); }
    if mode == 12 { body.push(10); }
    if mode != 13 { envelope(10, body, raw); }
    if mode == 14 { raw.append("\x0a\0"); }
    if mode == 15 { raw.pop(); }
    if other != 0 {
        var extra = str("\x0a\x01z\x12\x09\x0a\x01p\x12\x01v\x1a\x01n\x20\x01");
        if other == 2 { extra[10] = 117; }
        if other == 3 { extra[2] = 115; }
        envelope(10, extra, raw);
    }
    var out = cloud_sandbox::State { p, "old", true, true };
    let rc = cloud_sandbox::pod_list(raw, p, out);
    let hit = mode < 2 && mark == 0;
    let want = (hit || mode == 6 || mode == 13) && other != 2 && (other != 3 || mode == 13);
    let post = if !want { out.id[..] == "old" && out.ready && out.stopped } else if hit { out.id[..] == "s" && out.pod.uid[..] == "u" && out.ready == (mode == 0) && !out.stopped } else { out.id.len == 0 && !out.ready };
    law(1266 + i, want, rc == 0, post);
}
fn worker_case(i: i64) {
    let mode = i % 16; let mark = i / 16 % 4; let state = i / 64;
    let key = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
    let p = cloud_sandbox::Pod { "p", "u", "n", 0, key }; let s = cloud_sandbox::State { p, "s", true, false };
    var body = str("\x0a\x01c\x12\x01s\x1a\x03\x0a\x01w\x22\x03\x0a\x01i\x38\x01\x52\x01x");
    if mode == 1 { body[5] = 122; }
    if mode == 2 { body[10] = 122; }
    if mode == 3 { body[15] = 122; }
    if mode == 4 { body[17] = 0; }
    if mode == 5 { body[20] = 32; }
    if mode == 6 { body.append("\x12\x01s"); }
    if mode == 7 { body.append("\x30\x01\x30\x01"); }
    if mode == 8 { body.append("\x0a\x01c"); }
    if mode == 9 { body.append("\x52\x01x"); }
    if mode == 10 { body[2] = 0; }
    if mode == 11 { body[8] = 16; }
    if mode == 12 { body[13] = 16; }
    if state != 0 { body.push(48); body.push(state as u8); }
    if mark != 1 { stamp(74, if mark == 2 { "wrong" } else { key }, body); }
    if mark == 3 { stamp(74, key, body); }
    var raw = str("");
    if mode != 13 { envelope(10, body, raw); }
    if mode == 14 { envelope(10, body, raw); }
    if mode == 15 { raw.pop(); }
    var out = cloud_sandbox::Instance { .. }; out.worker.id = "old"; out.image_id = "prior";
    let ok = cloud_sandbox::worker_list(raw, s, "w", "i", out) == 0;
    let want = mode == 13 || (mode == 0 && mark == 0 && state < 3);
    let post = if !want { out.worker.id[..] == "old" && out.image_id[..] == "prior" } else if mode == 13 { out.worker.id.len == 0 && out.sandbox.id[..] == "s" } else { out.worker.id[..] == "c" && out.worker.phase == state + 1 && out.worker.name[..] == "w" && out.worker.sandbox[..] == "s" && out.image_id[..] == "x" };
    law(1522 + i, want, ok, post);
}
fn manifest_case(i: i64) {
    let mode = i % 16; let kind = i / 16 % 2; let command = i / 32;
    let args = ["[\"/app\"]", "[\"/app\",\"x\"]", "[\"\"]", "[\"a\\u0000b\"]"];
    var body = str("{\"apiVersion\":\"v1\",\"kind\":\"", if kind == 0 { "Pod" } else { "Job" }, "\",\"metadata\":{\"name\":\"p\",\"namespace\":\"n\",\"uid\":\"u\"");
    if mode == 1 { body.append(",\"uid\":\"u\""); }
    if mode == 2 { body.append(",\"labels\":{}"); }
    let restart = if mode == 3 { "Always" } else { "Never" };
    body.append(str("},\"spec\":{\"restartPolicy\":\"", restart, "\",\"containers\":["));
    let image = if mode == 4 { "../app" } else { "app:1" };
    let pull = if mode == 5 { "Always" } else { "Never" };
    body.append(str("{\"name\":\"w\",\"image\":\"", image, "\",\"imagePullPolicy\":\"", pull, "\",\"command\":", args[command]));
    if mode == 6 { body.append(",\"command\":[]"); }
    if mode == 7 { body.append(",\"args\":[]"); }
    if mode == 8 { body.append(",\"securityContext\":{}"); }
    body.push(125);
    if mode == 9 { body.append(",{}"); }
    body.push(93);
    if mode == 10 { body.append(",\"hostNetwork\":true"); }
    if mode == 11 { body.append(",\"containers\":[]"); }
    body.push(125);
    if mode == 12 { body.append(",\"kind\":\"Pod\""); }
    if mode != 13 { body.push(125); }
    if mode == 14 { body.append("{}"); }
    if mode == 15 { body.append("\n"); }
    var out = cloud_sandbox::Manifest { .. }; out.name = "old";
    let ok = cloud_sandbox::parse_pod(body, out);
    let want = kind == 0 && command < 2 && (mode == 0 || mode == 15);
    let post = if !want { out.name[..] == "old" } else { out.pod.uid[..] == "u" && out.pod.binding.len == 64 && out.name[..] == "w" && out.image[..] == "app:1" && out.argv[..] == (if command == 0 { "/app" } else { "/app\0x" }) };
    law(1778 + i, want, ok, post);
}

fn add_row(raw: u8[>..]&, id: u8, name: u8, phase: i64, key: const u8[:], mode: i64) {
    var body = str("\x0a\x01c\x12\x01s\x1a\x03\x0a\x01w\x22\x03\x0a\x01i\x38\x01\x52\x01x");
    body[2] = id; body[10] = name;
    if mode == 6 { body[5] = 121; }
    if mode == 7 { body[15] = 122; }
    if mode == 8 { body[17] = 0; }
    if mode == 9 { body.append("\x52\x01q"); }
    body.push(48); body.push((phase - 1) as u8);
    if mode != 10 { stamp(74, if mode == 11 { "mismatch" } else { key }, body); }
    envelope(10, body, raw);
}
fn group_case(i: i64) {
    let phases = [i % 4, i / 4 % 4, i / 16 % 4]; let mode = i / 64;
    let key = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
    let p = cloud_sandbox::Pod { "p", "u", "n", 0, key }; let s = cloud_sandbox::State { p, "s", true, false };
    var plan = cloud_sandbox::Plan { pod: p, count: 3, .. };
    let names = ["a", "b", "c"]; let ids = ["x", "y", "z"];
    var raw = str("");
    for j in 3 {
        plan.specs[j].name = names[j]; plan.specs[j].image = "i";
        let k = if mode == 1 { 2 - j } else if mode == 2 { (j + 1) % 3 } else { j };
        if phases[k] > 0 { add_row(raw, ids[k][0], names[k][0], phases[k], key, 0); }
    }
    if mode == 3 { add_row(raw, 113, 100, 2, key, mode); }
    if mode == 4 || mode == 5 {
        raw.clear();
        add_row(raw, 120, 97, 1, key, 0);
        add_row(raw, if mode == 4 { 120 } else { 121 }, if mode == 4 { 98 } else { 97 }, 2, key, 0);
    }
    if mode >= 6 && mode <= 11 { add_row(raw, 114, 97, 1, key, mode); }
    if mode == 12 { raw.append("\x0a\x02\x01"); }
    if mode == 13 { raw.append("\x08\0"); }
    if mode == 14 { plan.pod.uid = "other"; }
    if mode == 15 { plan.pod.binding = "other"; }
    var out = cloud_sandbox::Workload { .. }; out.sandbox.id = "old"; out.items[0].worker.id = "preserved";
    let ok = cloud_sandbox::workload_list(raw, s, plan, out) == 0; let want = mode < 3;
    var post = out.sandbox.id[..] == "old" && out.count == 0 && out.items[0].worker.id[..] == "preserved";
    if want {
        post = out.sandbox.id[..] == "s" && out.count == 3;
        for j in 3 {
            let c = out.items[j].worker;
            post = post && c.phase == phases[j] && c.id[..] == (if phases[j] == 0 { "" } else { ids[j] });
            if phases[j] > 0 { post = post && c.sandbox[..] == "s" && c.name[..] == names[j] && out.items[j].image_id[..] == "x"; }
        }
    }
    law(1906 + i, want, ok, post);
}
fn step_case(i: i64) {
    let a = i % 4; let b = i / 4 % 4; let c = i / 16 % 4;
    let mode = i / 64 % 3; let desired = i < 192;
    var w = cloud_sandbox::Workload { count: 3, .. };
    if mode > 0 { w.sandbox.id = "s"; w.sandbox.ready = mode == 2; }
    w.items[0].worker.phase = a; w.items[1].worker.phase = b; w.items[2].worker.phase = c;
    let create = if mode == 0 { 3 } else if mode == 1 { -1 } else if a <= 1 { 0 } else if b <= 1 { 1 } else if c <= 1 { 2 } else { -1 };
    let remove = if mode == 0 { -1 } else if c != 0 { 2 } else if b != 0 { 1 } else if a != 0 { 0 } else { 3 };
    let expected = if desired { create } else { remove };
    let actual = cloud_sandbox::select_step(w, desired);
    law(2930 + i, expected >= 0, actual >= 0, actual == expected);
}

fn cgroup_cases() {
    let uids = ["u", "x-y", "a0123456789", "12345678-abcd-0123-abcd-0123456789ab", "", "-a", "a/", "../p"];
    var index = 3314;
    for i in uids.len { for active in 2 { for saved in 3 { for attempt in [0, 1, 4294967295, 4294967296] {
        let uid = uids[i];
        var input = cloud_sandbox::Pod { "p", uid, "n", attempt, "", active == 1 };
        var prior = input; prior.grouped = saved == 2;
        var original = cloud_sandbox::Pod { .. };
        let valid = i < 4 && attempt <= 4294967295;
        let ready = cloud_sandbox::intent(prior, "w", "app:1", ["/app"], original);
        if saved != 0 { input.binding = original.binding; }
        var result = cloud_sandbox::Pod { name: "old", .. };
        let ok = cloud_sandbox::intent(input, "w", "app:1", ["/app"], result);
        let want = valid && (saved == 0 || saved == active + 1);
        var post = result.name[..] == "old" && result.binding.len == 0;
        if ok {
            let config = cloud_sandbox::pod_config(result);
            let path = str("/kubepods/besteffort/pod", uid);
            var tail = str("");
            if active == 1 {
                tail.push(66); tail.push((path.len + 6) as u8); tail.push(10); tail.push(path.len as u8); tail.append(path);
            } else { tail.append("\x42\x04"); }
            tail.append("\x12\x02\x0a\0");
            post = result.grouped == (active == 1) && result.binding.len == 64 && ends_with(config, tail) && ((find(config, path) >= 0) == (active == 1));
        }
        law(index, want, ok, post && ready == valid); index += 1;
    } } } }
}
