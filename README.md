# Rose Bud Server 一键部署脚本

配套客户端：[lincheuk/FlClash Releases](https://github.com/lincheuk/FlClash/releases)（`v0.9.7-pre.1` 起原生支持 `bud` 协议与 `bud://` 分享链接）

## 一键安装命令（Linux x86_64 / arm64 VPS）

### 交互式向导（推荐）
```bash
curl -fsSL https://raw.githubusercontent.com/lincheuk/FlClash/deploy/deploy-bud.sh | sudo bash
```

### 非交互预设模式
```bash
# 1) Stealth 默认推荐（UDP 443 + 端口跳跃 20000-20015 + BBR）
curl -fsSL https://raw.githubusercontent.com/lincheuk/FlClash/deploy/deploy-bud.sh | sudo bash -s -- install --yes --port 443 --hop-ports 20000-20015

# 2) Brutal 高速固定带宽（上行 50M / 下行 100M）
curl -fsSL https://raw.githubusercontent.com/lincheuk/FlClash/deploy/deploy-bud.sh | sudo bash -s -- install --yes --cc brutal --up-mbps 50 --down-mbps 100

# 3) HTTP/3 伪装模式（自动自签证书 + FlClash 自动证书指纹绑定 pin）
curl -fsSL https://raw.githubusercontent.com/lincheuk/FlClash/deploy/deploy-bud.sh | sudo bash -s -- install --yes --appearance h3 --self-signed --sni cdn.example.com
```

## 输入 `bud` 进入管理（自动注册 `/usr/local/bin/bud` 与别名 `rose-bud`）

安装完成后，在终端**直接输入 `bud`** 即可打开交互式管理面板（非 root 用户会自动调用 `sudo` 提权），支持查看链接/二维码、多用户管理、服务启停、实时日志、重新配置、升级与清理卸载：

```bash
bud                   # 打开交互式管理面板（最常用）
bud show              # 查看 bud:// 分享链接、二维码与 YAML 路径
bud users             # 列出所有用户及各自专属 bud:// 分享链接
bud add-user alice    # 新增用户并输出专属 bud:// 分享链接
bud del-user alice    # 删除指定用户（至少保留 1 位用户）
bud reconfig          # 交互式或传参重新配置节点与密钥
bud update            # 更新 rose 服务端核心与 bud 管理脚本（保留配置）
bud start | stop      # 启动或停止服务
bud status | logs     # 查看运行状态或实时日志
bud del-config        # 停止服务并清空服务端/客户端配置与自签证书（保留程序）
bud purge             # 彻底删除服务、程序及全部配置与证书
```

> 已安装旧版（仅注册 `rose-bud`）的服务器，可直接重新执行一次 `curl -fsSL https://raw.githubusercontent.com/lincheuk/FlClash/deploy/deploy-bud.sh | sudo bash` 即可自动升级并注册 `bud` 命令，且保留现有配置。
