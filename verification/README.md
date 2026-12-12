# 有限域契约验证

- 实现提交 `36ace5b41ab98c00366ff41f869176ea0d7cb7a7`，工具 `k v0.4.1-65-gaa152f5 (runtime ad0b647c1a57)`
- [端到端程序](../tests/e2e.k) 通过。验证范围为纯 K 通过已连接的可信 CRI v1 gRPC 端点请求 Linux Pod 沙箱。限小写标签形式名称、UID、ID，默认运行时，固定日志目录规则。每次消费一条连接，首次只记录返回 ID，重放按 ID 和完整元数据确认就绪，清理分停止和删除两步。失败保留上次观测值，超时或无效应答须外部对账，不可据旧值断言当前状态。未连接真实 containerd、运行容器、验证内核隔离、处理并发或自动查找丢失的 ID。
- [独立判据及枚举](model.k) 生成 240 个观察值，期望为真的有 6 个，为假的有 234 个。
- 输入边界为四种 ID、五种状态编码、四种元数据与三种先前状态组合，含缺省 READY、重复字段、跨 UID 和 attempt 错配。独立 HTTP/2 回环另测请求路径、拒绝、超时、状态查询、停止和删除失败重试。未枚举分片或运行时故障。
- 契约文件 SHA-256 为 `981bb2cfec0641e88a262f4a7f1ac0bd5bd1493df484a4c4ddd25eb3d68befd7`。

## 结果

```text
states: 479 generated, 240 distinct, 0 left on queue, depth 2
actions (times enabled): Done=239 Evaluate=239
VERDICT: PASS
states: 481 generated, 241 distinct, 0 left on queue, depth 2
actions (times enabled): Done=240 Evaluate=240
VERDICT: PASS
```

TLC 穷举前 N−1 和全部 N 个观察值。每个编号由 K 测试程序的循环确定。每行包含编号、独立预期、实际判定与后置条件。模型校验判定相符且后置条件成立。检查对象是实际 K 代码在有限域内的结果表，不覆盖未枚举输入、真实并发交错、编译器正确性或外部服务行为。

## 反例

在临时副本把 `f.bits > 1` 改为 `f.bits > 2` 后，第 36 号观察值出现反例。预期 0，实际 1，后置条件 1。模型中反转 Observed 判断也触发 ContractHolds 违规。原始源码未被更改。

## 复核

运行 `k run tests/e2e.k` 和 `k run verification/model.k`。正式复核使用 kense 主仓库的 [验证脚本](https://github.com/kense-labs/kense/blob/main/ecosystem/verify.py) 和 dmoka/skills 的 model-check-design 工具。
