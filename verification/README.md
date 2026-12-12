# 有限域契约验证

- 实现提交 `65de94294ce4ead8a638b43fa1275a5ed087ad57`，工具 `k v0.4.1-65-gaa152f5 (runtime ad0b647c1a57)`
- [端到端程序](../tests/e2e.k) 通过。验证范围为纯 K 通过已连接的可信 CRI v1 gRPC 端点请求 Linux Pod 沙箱。限小写标签形式名称、UID、ID，默认运行时，固定日志目录规则。每次消费一条连接，首次只记录返回 ID，重放按 ID 和完整元数据确认就绪，清理分停止和删除两步。失败保留上次观测值，超时或无效应答须外部对账，不可据旧值断言当前状态。支持同一沙箱下 attempt 为零的容器创建、启动、查询、停止、删除，验证 ID、容器名和退出码。Linux ARM64 隔离环境已用 containerd 测试本地镜像。未实现镜像拉取、完整容器配置、自动对账或并发控制。 network_status 独立读取 CRI 就绪沙箱的主地址和可选另一地址族的次地址，核对身份、状态和地址格式，全部有效后才替换输出。仅支持点分十进制 IPv4 和纯十六进制 IPv6，不接受同族多地址。地址解析不保证可达、归属或路由。 纯 K CRI v1 镜像状态、按需预拉取、ID 确认和显式删除。单次回复失败保留原状态，运行时执行下载与解包。
- [独立判据及枚举](model.k) 生成 1266 个观察值，期望为真的有 41 个，为假的有 1225 个。
- 输入边界为四种 ID、五种状态编码、四种元数据与三种先前状态组合，含缺省 READY、重复字段、跨 UID 和 attempt 错配。独立 HTTP/2 回环另测请求路径、拒绝、超时、状态查询、停止和删除失败重试。未枚举分片或运行时故障。另有五种容器状态编码、五种身份、三种历史阶段与两类退出码，检查阶段不可回退、身份及退出码不被污染。保留原有 240 项沙箱检查，追加 150 项容器检查，因此两组 TLC 的观察数从 239、240 扩展至 389、390。 保留 390 项，新增 10 种主地址、5 种附加字段和 6 种沙箱条件组合，两个范围扩展为 689 和 690。HTTP/2 回环另测双栈切换至单栈、损坏的嵌套字段、拒绝和重复。 保留 690 项。新增六种镜像初态、两个请求名称、三种方法、十六种响应的 576 项，覆盖名称绑定、缺失、阶段约束、拉取 ID、固定标记及失败保护。TLC 边界增至 1265、1266。不证明运行时缓存、外部仓库、并发改名、认证或网络调度。
- 契约文件 SHA-256 为 `e78aa8830ac7fe62f4505608c511c211c26dfe3ddffa532e46e529e372cba714`。

## 结果

```text
states: 2531 generated, 1266 distinct, 0 left on queue, depth 2
actions (times enabled): Done=1265 Evaluate=1265
VERDICT: PASS
states: 2533 generated, 1267 distinct, 0 left on queue, depth 2
actions (times enabled): Done=1266 Evaluate=1266
VERDICT: PASS
```

TLC 穷举前 N−1 和全部 N 个观察值。每个编号由 K 测试程序的循环确定。每行包含编号、独立预期、实际判定与后置条件。模型校验判定相符且后置条件成立。检查对象是实际 K 代码在有限域内的结果表，不覆盖未枚举输入、真实并发交错、编译器正确性或外部服务行为。

## 反例

在临时副本把 `if s.phase == 2 && candidate.id[..] != s.id[..] { return 3; }` 改为 `if s.phase == 2 && candidate.id.len == 0 { return 3; }` 后，第 791 号观察值出现反例。预期 0，实际 1，后置条件 0。模型中反转 Observed 判断也触发 ContractHolds 违规。原始源码未被更改。

## 复核

运行 `k run tests/e2e.k` 和 `k run verification/model.k`。正式复核使用 kense 主仓库的 [验证脚本](https://github.com/kense-labs/kense/blob/main/ecosystem/verify.py) 和 dmoka/skills 的 model-check-design 工具。
