import std;
import cloud_sandbox from "..";
import net;
fn response(peer: i64, body: const u8[:], denied: bool) {
    var wire = str("\0\0\0\x04\0\0\0\0\0\0\0\x0e\x01\x04\0\0\0\x01\x88\x5f\x8b\x1d\x75\xd0\x62\x0d\x26\x3d\x4c\x4d\x65\x64\0\0");
    wire.push((5 + body.len) as u8); wire.append("\0\0\0\0\0\x01\0\0\0\0"); wire.push(body.len as u8); wire.append(body);
    wire.append("\0\0\x0f\x01\x05\0\0\0\x01\x00\x0bgrpc-status\x01"); wire.append(if denied { "7" } else { "0" });
    assert(net::write_all(peer, wire));
}
fn main() {
    image_calls();
    let l = net::listen_tcp("127.0.0.1", 0); assert(l > 0); defer net::close(l);
    let pod = cloud_sandbox::Pod { "p", "u", "n", 0 }; var s = cloud_sandbox::State { .. };
    let methods = ["RunPodSandbox", "RunPodSandbox", "RunPodSandbox", "PodSandboxStatus", "PodSandboxStatus", "StopPodSandbox", "RemovePodSandbox", "RemovePodSandbox"];
    for i in 8 {
        let fd = net::connect_tcp("127.0.0.1", net::local_port(l), 1000); let peer = net::accept(l, 1000); assert(fd > 0 && peer > 0 && net::set_timeout(peer, 1000, 1000)); defer net::close(peer);
        if i != 0 { response(peer, if i == 2 { "\x0a\x01s" } else if i == 3 { "\x0a\x0e\x0a\x01s\x12\x09\x0a\x01p\x12\x01u\x1a\x01n" } else { "" }, i == 1 || i == 6); }
        var rc = 0; if i < 5 { rc = cloud_sandbox::launch_isolated(fd, pod, if i == 0 { 20 } else { 1000 }, s); } else { rc = cloud_sandbox::cleanup(fd, 1000, s); }
        let expected = [2, 4, 0, 0, 3, 0, 4, 0]; assert(rc == expected[i]);
        assert(s.ready == (i == 3 || i == 4) && s.stopped == (i == 5 || i == 6) && s.id[..] == (if i >= 2 && i < 7 { "s" } else { "" }));
        var req = str(""); loop { let n = net::read(peer, req, 2048); assert(n >= 0); if n == 0 { break; } }
        assert(find(req, str("/runtime.v1.RuntimeService/", methods[i])) >= 0);
        if i < 3 { assert(find(req, "/var/log/pods/n_p_u") >= 0 && find(req, "\x42\x04\x12\x02\x0a\x00") >= 0); } else { assert(find(req, "\x0a\x01s") >= 0); }
    }
    assert(cloud_sandbox::sandbox_diagnostic(4) == "runtime refused"); workload(l); addresses(l); print("E2E OK");
}
fn workload(l: i64) {
    let s = cloud_sandbox::State { cloud_sandbox::Pod { "p", "u", "n", 0 }, "s", true, false }; var c = cloud_sandbox::Container { .. };
    let methods = ["CreateContainer", "StartContainer", "StartContainer", "ContainerStatus", "ContainerStatus", "RemoveContainer"];
    let expected = [0, 4, 0, 3, 0, 0]; let phase = [1, 1, 2, 2, 3, 0];
    for i in 6 {
        let fd = net::connect_tcp("127.0.0.1", net::local_port(l), 1000); let peer = net::accept(l, 1000); assert(fd > 0 && peer > 0 && net::set_timeout(peer, 1000, 1000)); defer net::close(peer);
        response(peer, if i == 0 { "\x0a\x01x" } else if i == 4 { "\x0a\x0c\x0a\x01x\x12\x03\x0a\x01w\x18\x02\x38\x07" } else { "" }, i == 1);
        let command = ["/app", "run"];
        let rc = if i == 0 { cloud_sandbox::create_container(fd, s, "w", "local/app:1", command, 1000, c) } else { cloud_sandbox::control(fd, methods[i], 1000, c) };
        assert(rc == expected[i] && c.phase == phase[i] && c.exit_code == (if i == 4 { 7 } else { -1 }));
        var req = str(""); loop { let n = net::read(peer, req, 2048); assert(n >= 0); if n == 0 { break; } }
        assert(find(req, str("/runtime.v1.RuntimeService/", methods[i])) >= 0);
        if i == 0 { assert(find(req, "local/app:1") >= 0 && find(req, "w.log") >= 0 && find(req, "/app") >= 0); }
    }
}
fn addresses(l: i64) {
    let s = cloud_sandbox::State { cloud_sandbox::Pod { "p", "u", "n", 0 }, "s", true, false };
    var result = cloud_sandbox::Network { .. };
    for i in 5 {
        let fd = net::connect_tcp("127.0.0.1", net::local_port(l), 1000); let peer = net::accept(l, 1000);
        assert(fd > 0 && peer > 0 && net::set_timeout(peer, 1000, 1000)); defer net::close(peer);
        let a = "\x0a\x0910.45.0.2"; let b = "\x12\x09\x0a\x07fd00::2";
        let network = str(a, if i == 1 { a } else if i == 2 { "\x12\x08\x0a" } else if i == 4 { "" } else { b });
        var payload = str("\x0a\x01s\x12\x09\x0a\x01p\x12\x01u\x1a\x01n\x2a");
        payload.push(network.len as u8); payload.append(network);
        var raw = str("\x0a"); raw.push(payload.len as u8); raw.append(payload);
        response(peer, raw, i == 3);
        let rc = cloud_sandbox::network_status(fd, s, 1000, result);
        assert(rc == (if i == 3 { 4 } else if i == 0 || i == 4 { 0 } else { 3 }));
        assert(result.primary.text[..] == "10.45.0.2" && result.secondary.text[..] == (if i == 4 { "" } else { "fd00::2" }));
        var req = str(""); while net::read(peer, req, 2048) > 0 {}
        assert(find(req, "/runtime.v1.RuntimeService/PodSandboxStatus") >= 0 && find(req, "\x0a\x01s") >= 0);
    }
}

fn image_calls() {
    let l = net::listen_tcp("127.0.0.1", 0); assert(l > 0); defer net::close(l);
    var s = cloud_sandbox::Image { .. };
    let methods = ["ImageStatus", "PullImage", "PullImage", "ImageStatus", "ImageStatus", "RemoveImage", "RemoveImage", "ImageStatus", "ImageStatus"];
    let expected = [0, 4, 0, 3, 0, 3, 0, 3, 0]; let phases = [1, 1, 2, 2, 3, 3, 4, 4, 1];
    let found = "\x0a\x0c\x0a\x01x\x12\x05app:1\x20\x08";
    for i in 9 {
        let fd = net::connect_tcp("127.0.0.1", net::local_port(l), 1000); let peer = net::accept(l, 1000);
        assert(fd > 0 && peer > 0 && net::set_timeout(peer, 1000, 1000)); defer net::close(peer);
        let body = if i == 2 { "\x0a\x01x" } else if i == 3 { "\x0a\x0c\x0a\x01y\x12\x05app:1\x20\x08" } else if i == 4 || i == 7 { found } else if i == 5 { "bad" } else { "" };
        response(peer, body, i == 1);
        assert(cloud_sandbox::image_rpc(fd, methods[i], "app:1", 1000, s) == expected[i] && s.phase == phases[i]);
        var req = str(""); loop { let count = net::read(peer, req, 2048); assert(count >= 0); if count == 0 { break; } }
        assert(find(req, str("/runtime.v1.ImageService/", methods[i])) >= 0 && find(req, "\x0a\x07\x0a\x05app:1") >= 0);
    }
    assert(!cloud_sandbox::image_allowed("PullImage", "app:2", s));
    assert(cloud_sandbox::image_reply("ImageStatus", "app:1", found, s) == 0 && s.size == 8);
    assert(!cloud_sandbox::image_allowed("PullImage", "app:1", s));
    s.pinned = true; assert(!cloud_sandbox::image_allowed("RemoveImage", "app:1", s));
    let digest = "app@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
    var inner = str("\x0a\x01z\x20\x01"); cloud_sandbox::field(inner, 26, digest);
    var wire = str(""); cloud_sandbox::field(wire, 10, inner);
    var pinned = cloud_sandbox::Image { .. };
    assert(cloud_sandbox::image_reply("ImageStatus", digest, wire, pinned) == 0 && pinned.id[..] == "z");
    var blank = cloud_sandbox::Image { .. }; assert(!cloud_sandbox::image_allowed("ImageStatus", "../unsafe", blank));
}
