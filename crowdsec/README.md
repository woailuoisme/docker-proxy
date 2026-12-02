# CrowdSec + Caddy 协同防护

CrowdSec 读 Caddy 的访问日志做行为分析，把判定出的恶意 IP 下发给 Caddy 内置的 bouncer 插件阻断。

两者分工明确，不要混用：

| 层 | 位置 | 负责 |
| --- | --- | --- |
| `waf.conf` | Caddy 进程内 | 静态规则：恶意 UA、敏感文件、路径穿越、SQLi/XSS 特征，命中即 `abort` |
| CrowdSec | 独立容器 | 动态行为判定：爆破、扫描、撞库、爬虫频率，跨站点累计，命中后封 IP |

## 数据流

```text
Caddy（JSON 访问日志 /var/log/caddy/access.log）
   │  只读挂载同一宿主目录 LOG_PATH/caddy
   ▼
crowdsec：acquis 采集 → caddy parser → scenarios 判定
   │  LAPI :8080（仅 Docker 网络内可达）
   ▼
caddy：crowdsec bouncer 每 15s 拉取 decisions，命中 IP 直接拒绝
```

## 目录结构

```text
crowdsec/
├── docker-compose.yml                  # 采集器 + LAPI，加入 proxy 网络供 caddy 访问
├── README.md
└── config/
    ├── acquis.d/caddy.yaml             # 采集 /var/log/caddy/access.log
    └── parsers/s02-enrich/custom-whitelists.yaml  # 私网/回环白名单，防误封
```

## 部署

1. `.env` 里准备共享密钥（caddy 与 crowdsec 两侧必须一致，缺任一侧启动即报错）：

```bash
echo "CROWDSEC_BOUNCER_KEY_CADDY=$(openssl rand -hex 32)" >> .env
```

2. 启动：

```bash
docker compose up -d crowdsec caddy
docker compose logs -f crowdsec
```

3. 确认 bouncer 已注册、Caddy 已拉到决策：

```bash
docker compose exec crowdsec cscli bouncers list
docker compose logs caddy | grep -i crowdsec
```

`cscli bouncers list` 里的 `caddy` 有 `last_pull` 时间即正常。

## 关键约束

**访问日志必须是 JSON 且落盘。** `caddy/config/snippets/request-log.conf` 用 `output file` + `format json` 写入 `/var/log/caddy/access.log`，并限制 `roll_size 10MiB` / `roll_keep 5`。改成 transform 自定义文本格式后 CrowdSec 的 caddy parser 会全部解析失败，表现为 `cscli metrics` 里采集行数增长但场景零命中。

**LAPI 不对外暴露。** `8080` 只在 `proxy` 网络内可达，caddy 用 `http://crowdsec:8080` 访问，不要加 `ports:`。

**规则集按实际网关装。** 当前 `COLLECTIONS` 只含 `caddy`、`http-cve`、`base-http-scenarios`、`whitelist-good-actors`。`appsec-*` 系列需要网关把请求体转发给 CrowdSec AppSec 端口，本项目未接入，装了也不会生效。

## 常用命令

```bash
# 当前生效的封禁
docker compose exec crowdsec cscli decisions list

# 手动封禁 / 解封（测试用）
docker compose exec crowdsec cscli decisions add --ip 203.0.113.7 --duration 4h --reason manual
docker compose exec crowdsec cscli decisions delete --ip 203.0.113.7

# 命中情况与解析统计
docker compose exec crowdsec cscli alerts list
docker compose exec crowdsec cscli metrics

# 确认白名单生效
docker compose exec crowdsec cscli parsers list
```

## 排障

| 现象 | 排查方向 |
| --- | --- |
| `cscli metrics` 无采集行数 | caddy 未写文件：检查 `logs/caddy/access.log` 是否存在、`LOG_PATH` 两侧是否指向同一宿主目录 |
| 有采集行数但无 alerts | 场景未触发，属正常；可用 `cscli decisions add` 验证链路是否通 |
| bouncer 拉不到决策 | 两侧密钥不一致；或 caddy 未与 crowdsec 同处 `proxy` 网络 |
| 本地/内网被误封 | 检查 `custom-whitelists.yaml` 是否被挂载解析（`cscli parsers list`） |
| Caddy 启动报 `directive 'crowdsec' is not an ordered HTTP handler` | 缺少全局 `order crowdsec first` |
