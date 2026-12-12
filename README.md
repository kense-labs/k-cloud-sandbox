# k-cloud-sandbox

K0999 · 隔离进程接口 · **实验性实现** · [MIT](LICENSE) · [生态目录](https://github.com/kense-labs/kense/tree/main/ecosystem)

纯 K 通过已连接的可信 CRI v1 gRPC 端点请求 Linux Pod 沙箱。限小写标签形式名称、UID、ID，默认运行时，固定日志目录规则。每次消费一条连接，首次只记录返回 ID，重放按 ID 和完整元数据确认就绪，清理分停止和删除两步。失败保留上次观测值，超时或无效应答须外部对账，不可据旧值断言当前状态。支持同一沙箱下 attempt 为零的容器创建、启动、查询、停止、删除，验证 ID、容器名和退出码。Linux ARM64 隔离环境已用 containerd 测试本地镜像。未实现镜像拉取、完整容器配置、自动对账或并发控制。 network_status 独立读取 CRI 就绪沙箱的主地址和可选另一地址族的次地址，核对身份、状态和地址格式，全部有效后才替换输出。仅支持点分十进制 IPv4 和纯十六进制 IPv6，不接受同族多地址。地址解析不保证可达、归属或路由。

## 使用与验证

在消费项目运行 `k add kense-labs/k-cloud-sandbox` 和 `k lock`，然后在源码中使用 `import cloud_sandbox;`。

[实现](cloud_sandbox.k) · [端到端示例](tests/e2e.k) · [验证记录与反例](verification/README.md)

~~~sh
k install --locked --offline
k test --locked --offline
k verify
k build --locked --offline
~~~

四种 ID、五种状态编码、四种元数据与三种先前状态组合，含缺省 READY、重复字段、跨 UID 和 attempt 错配。独立 HTTP/2 回环另测请求路径、拒绝、超时、状态查询、停止和删除失败重试。未枚举分片或运行时故障。另有五种容器状态编码、五种身份、三种历史阶段与两类退出码，检查阶段不可回退、身份及退出码不被污染。保留原有 240 项沙箱检查，追加 150 项容器检查，因此两组 TLC 的观察数从 239、240 扩展至 389、390。 保留 390 项，新增 10 种主地址、5 种附加字段和 6 种沙箱条件组合，两个范围扩展为 689 和 690。HTTP/2 回环另测双栈切换至单栈、损坏的嵌套字段、拒绝和重复。

[设计](DESIGN.md)、[接口草案](API.md)和[验收规划](ACCEPTANCE.md)保留立项时的约定。已验证边界以当前证据为准。
