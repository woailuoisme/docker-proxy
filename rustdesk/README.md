# RustDesk 自建中继服务器

官方 OSS 服务端，两个进程、同一份数据目录：

| 服务     | 作用                              | 必需端口                                    |
| -------- | --------------------------------- | ------------------------------------------- |
| `hbbs` | ID 注册 / 会合 / 打洞（NAT 检测） | `21115/tcp`、`21116/tcp`、`21116/udp` |
| `hbbr` | 中继转发（打洞失败时走这里）      | `21117/tcp`                               |

`21118/21119` 为 Web 客户端专用端口，本项目未开放。官方警告：启用后 hbbs/hbbr 会信任这两个端口进来的 `X-Real-IP`/`X-Forwarded-For` 来判定客户端 IP 且**不校验**，任何能直连的人都能伪造 IP 绕过限流；只能通过「自行设置该头」的反向代理暴露，并用防火墙限定仅反代可连。

官方 `ufw` 示例放行 `21114:21119/tcp` + `21116/udp`（其中 21114 是 Pro 版控制台端口），本项目只用到 `21115-21117`，按最小暴露面收窄即可。

## 启动

```bash
docker compose -f rustdesk/docker-compose.yml up -d
docker compose logs -f hbbs
```

日志出现 `Listening on tcp/udp :21116` 即就绪。

## 客户端配置

服务端首次启动会在数据目录生成密钥对，公钥即客户端要填的 Key：

```bash
cat "${DATA_PATH:-./data/}rustdesk/id_ed25519.pub"
```

客户端 `设置 → 网络 → ID/中继服务器`：

| 字段       | 值                                                                  |
| ---------- | ------------------------------------------------------------------- |
| ID 服务器  | 服务器 IP 或域名；非默认端口写 `host:21116`，默认端口可省略 |
| 中继服务器 | 留空（客户端自动推导为 ID 服务器 + `21117`）；独立中继时才填 `host:21117` |
| Key        | 必填，上面的公钥，含末尾 `=`，不可截断 |

两端配置一致后，输入对方 ID 即可连接。批量部署用客户端「导出配置」生成配置串，避免手抄 Key 出错。

## 运维要点

**密钥必须备份。** `id_ed25519` + `id_ed25519.pub` 与 `db_v2.sqlite3` 同在数据目录内，丢失私钥只能重新生成并让所有客户端重新填写 Key。备份整个数据目录即可：

```bash
tar czf rustdesk-data-$(date +%F).tgz -C "${DATA_PATH:-./data/}" rustdesk
```

**端口必须同时放行 TCP 与 UDP**（`21116`）。只开 TCP 的现象是服务器日志正常、客户端状态一直「未就绪 / Not Ready」。云主机安全组与主机防火墙（ufw/firewalld）是两层，都要开。

**中继防滥用。** `hbbr` 的 `KEY` 默认留空是官方有意为之——等于**关闭中继密钥校验，任何客户端都能使用中继**；`-k _` 让它加载与 hbbs 同一对密钥，中继不再对任意客户端开放。带宽默认单会话 128 Mb/s、总计 1024 Mb/s，本项目已下调为 32 / 256，需要更紧可继续调：

```yaml
    environment:
      - SINGLE_BANDWIDTH=32
      - TOTAL_BANDWIDTH=128
```

**host 网络（Linux）。** 官方 Docker 文档原话：`For most Linux deployments, Docker Compose with network_mode: "host" is the simplest and most reliable option.`（未使用 “recommended” 一词；Pro 文档则明确写 recommended。）同时也注明「平台有连接问题就去掉 `--net=host`」。作用是让服务看到真实客户端 IP 而非 `172.17.0.1`，NAT 类型检测更准；代价是没有端口隔离，会与宿主机其他服务争 `21115-21117`，需自行用防火墙收口。可与端口映射二选一：

```yaml
    network_mode: host
```

`hbbs`、`hbbr` 都要改，并删除各自 `ports:`。macOS / Windows 不支持 host 网络，保持端口映射。

**升级。** 官方示例用 `:latest` 并配 `AutoUpdate=registry`（Podman），未建议锁版本；本项目固定 `1.1.16` 是为可复现与可回滚，属自选策略。改 tag 后重建即可，数据目录兼容：

```bash
docker compose -f rustdesk/docker-compose.yml pull && docker compose -f rustdesk/docker-compose.yml up -d
```

## 可选增强

需要强制走中继（关闭 P2P 直连）或预置密钥、开启 `ENCRYPTED_ONLY` 时，改用 s6 镜像 `rustdesk/rustdesk-server-s6:1`：它才识别 `RELAY`、`ENCRYPTED_ONLY`、`KEY_PUB`、`KEY_PRIV` 这些变量，数据目录为容器的 `/data`（挂载路径需同步改为 `/data`）。

## 故障排查

| 现象                 | 排查方向                                      |
| -------------------- | --------------------------------------------- |
| 状态一直「未就绪 / Not Ready」 | `21116/udp` 未放行；Key 与服务器不匹配 |
| 能连上但画面不通 | `21117/tcp` 未放行，打洞失败且中继不可用 |
| 外网可用、局域网内连不上 | NAT 环回：路由器启用 hairpin NAT，或用内网 DNS / hosts 把域名解析到服务器内网 IP |
| 客户端提示 Key 不匹配 | 数据目录未持久化，容器重建后重新生成了密钥对，需重新下发公钥 |
