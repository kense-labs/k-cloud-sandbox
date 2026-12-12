import std;
import cloud_sandbox from "..";
fn law(index: i64, expected: bool, actual: bool, post: bool) {
    print(index, " ", if expected { 1 } else { 0 }, " ", if actual { 1 } else { 0 }, " ", if post { 1 } else { 0 });
}
fn main() { var k = 0;
    let ids = ["\x0a\x01s", "\x0a\x01x", "", "\x0a\x01s\x0a\x01s"]; let flags = ["", "\x18\0", "\x18\x01", "\x18\x02", "\x18\0\x18\0"];
    let meta = ["\x12\x09\x0a\x01p\x12\x01u\x1a\x01n", "\x12\x09\x0a\x01p\x12\x01x\x1a\x01n", "\x12\x0b\x0a\x01p\x12\x01u\x1a\x01n\x20\x01", ""];
    for a in 4 { for b in 5 { for c in 4 { for d in 3 {
        let inner = str(ids[a], meta[c], flags[b]); var data = str("\x0a"); data.push(inner.len as u8); data.append(inner);
        let p = cloud_sandbox::Pod { "p", "u", "n", 0 }; var s = cloud_sandbox::State { p, "s", d == 1, d == 2 };
        let ok = cloud_sandbox::observe(data, s) == 0; let want = a == 0 && b < 3 && c == 0 && d < 2;
        law(k, want, ok, s.id[..] == "s" && s.pod.uid[..] == "u" && s.stopped == (d == 2) && s.ready == (if want { b < 2 } else { d == 1 })); k += 1;
    } } } } }
