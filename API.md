# 隔离进程接口接口草案

建议导入名为 `cloud_sandbox`。以下为讨论用伪签名，未承诺 K ABI。

```text
launch_isolated(input, options) -> Result
sandbox_diagnostic(error) -> Diagnostic
```

| 契约 | 含义 |
| --- | --- |
| 输入 | 资源声明及服务快照，首个夹具使用「为隔离进程接口构造最小有效资源声明及服务快照，调用 launch_isolated。对照组覆盖首次创建和相同声明再次执行」 |
| 成功 | 返回变更集与状态，可按[验收用例](ACCEPTANCE.md)复核 |
| 失败 | 保留错误分类和出错上下文。服务拒绝时不伪造成功状态 |
| 生命周期 | 调用方持有输入。跨调用保存的数据须显式复制或转移所有权 |

### CRI v1 ImageService

用空 Image 调用 ensure_image(socket, name, ms, state)。socket 是可信运行时的绝对 Unix 路径，最多 103 字节。每次先查询状态，镜像不存在才请求 PullImage，再次查询并核对镜像 ID。每次 RPC 独立连接，读写预算各自设置为 1 至 60000 毫秒范围内的 ms，不含连接时间。失败停在最后确认的阶段。重试仍先查询，运行时已更换镜像时需用新状态重新核对。

image_rpc(fd, method, name, ms, state) 消费已连接的描述符。ImageStatus、PullImage 和 RemoveImage 均保留调用方提供的名称，便于运行时执行镜像源重写。状态绑定原始名称。image_reply 可单独验证 protobuf 响应，拒绝不匹配的标签或摘要、重复标量、零大小及拉取后 ID 不一致。失败不修改状态。

| phase | 含义 | 后续操作 |
| --- | --- | --- |
| 0 | 未查询 | ImageStatus |
| 1 | 缺失 | PullImage 或重新查询 |
| 2 | 已返回拉取 ID | ImageStatus 确认相同 ID |
| 3 | 已核对 | 可查询，非 pinned 镜像允许显式 RemoveImage |
| 4 | 删除已应答 | ImageStatus 确认缺失 |

RemoveImage 由调用方单独触发，需自行确保名称没有被并发改指、镜像不再使用且可删除。状态查询确认的是引用消失，未检查共享层回收。镜像拉取由 CRI 运行时执行，未携带认证配置。当前只支持 sha256 摘要和不超过 65530 字节的响应。镜像源证书、授权和下载策略由运行时配置。

### 从本地 Pod 声明恢复

reconcile_pod(socket, body, wanted, ms, out) 接受可信本机 CRI Unix 路径及原始 Pod JSON。每次从 ListPodSandbox 和按沙箱 ID 过滤的 ListContainers 重建状态，退出容器还查询 ContainerStatus。调用方必须按 UID 串行执行，并保留原始声明用于删除。out 是观测结果，不用作重试依据。失败时保持 out 不变，运行时可能已经执行操作。

parse_pod 只接受下列字段，重复、缺失或额外字段均拒绝。正文至多 32768 字节。名称及命名空间使用小写字母、数字和中划线，最多 63 字节。UID 沿用相同字符集，最多 128 字节。command 为 1 至 64 个无 NUL 字符串，首项非空，单项最多 4096 字节，序列化后的声明摘要输入最多 12000 字节。

~~~json
{"apiVersion":"v1","kind":"Pod","metadata":{"name":"worker","namespace":"default","uid":"u-1"},"spec":{"restartPolicy":"Never","containers":[{"name":"task","image":"localhost/example/task:1","imagePullPolicy":"Never","command":["/task"]}]}}
~~~

仅支持单容器、预装镜像、attempt 0 和 Never 重启策略。应用层也可直接调用 reconcile 传入 Pod、容器名、镜像和命令。intent 将 Pod 元数据及上述参数按长度编码后计算 SHA-256，作为沙箱和容器的 kense.io/intent 注解。注解用于发现声明漂移，不提供身份认证。相同名称不同 UID 分别管理。遇到同 UID 元数据不符、重复 ID、注解不符、额外容器或容器归属不符时返回 5，拒绝接管。运行时须返回创建时间和容器 image_id。支持至多 256 个沙箱，单次 RPC 响应不超过 65530 字节。

- wanted 为真时，每次最多执行创建沙箱、创建容器、启动容器之一。就绪前等待下一次调用。运行中或已退出则保留原实例。返回 0 说明本轮操作成功，需通过 sandbox.ready 和 worker.phase 判断进度。
- wanted 为假时，停止并移除容器，之后停止并移除空沙箱。未启动容器在停止后直接移除。反复调用直到 sandbox.id 为空，再调用仍保持为空。
- 每次变更后重新查询并核对 ID。单次 RPC 的读写预算范围为 1 至 60000 毫秒。未覆盖调用方并发写入、跨调用一致快照、失联期间请求延迟生效、多容器 Pod、自动重建、滚动升级或节点注册。

### 多容器 Pod

reconcile_workload(socket, body, wanted, ms, out) 接受上述 JSON 格式的 1 至 8 个容器。容器名称必须唯一。parse_plan 拒绝缺失、重复及未支持字段。每个容器继续使用 Never 拉取策略和 Never 重启策略。单容器保留原声明摘要，可与 reconcile_pod 互操作。多容器以声明顺序组合各容器的摘要，任意容器改名、更换镜像、修改命令或调整声明顺序都会改变 Pod 摘要。

Workload.count 是声明的容器数。items 按声明顺序保存各容器，worker.phase 为 0 表示尚不存在。运行时列表顺序没有要求。所有记录都必须属于同一沙箱并符合 Pod 声明。额外容器、重复名称、重复 ID 和归属冲突均拒绝。先验证整个列表，再读取各退出状态，最后才能发出变更。任一检查失败都保留调用方输出。

- 每轮从运行时重新查询。创建时先建立沙箱，之后按声明顺序逐个创建、启动。运行中和已退出容器都会跳过。若沙箱暂未就绪则不改变实例。
- 删除时以相反顺序逐个停止和移除，确认无剩余容器后清理沙箱。变更后重新查询，要求本次目标及其余容器 ID 均符合预期。
- select_step 返回 0 至 count 减一的容器索引、count 表示操作沙箱，或 -1 表示无需操作或等待就绪。返回 0 的协调调用只表示本轮成功。按 UID 串行驱动，删除时仍须提供原声明。
- 未支持 initContainers、容器依赖和探针、自动重启、在线更新、并发写入或调用中断时的原子性。列表检查和后续 RPC 没有跨请求锁。

## BestEffort 资源组

parse_plan 和 reconcile_workload 的可选末参数 grouped 默认为 false。设为 true 时，当前无资源声明的 Pod 使用 /kubepods/besteffort/pod 加原始 UID 作为 Linux cgroup_parent。group_path(pod) 返回该路径，关闭分组或 UID 非法时返回空串。路径由库推导，不能从清单指定任意宿主路径。

创建沙箱和业务容器使用相同配置。父目录包含在每个容器的意图摘要中。恢复、重放和删除必须沿用原有分组设置，否则按身份冲突处理。只适用于具备相应权限的 cgroupfs 运行时。父组创建与回收依赖运行时及调用环境，不配置资源限额、委派或 systemd slice。
