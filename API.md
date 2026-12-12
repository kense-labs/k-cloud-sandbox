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
