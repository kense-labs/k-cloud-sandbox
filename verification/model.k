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
