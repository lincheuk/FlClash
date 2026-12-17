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

## 安装后日常管理
部署会自动将管理命令注册到 `/usr/local/bin/rose-bud`：
```bash
sudo rose-bud show            # 查看 bud:// 分享链接、二维码与 YAML 路径
sudo rose-bud add-user alice  # 新增用户并输出专属 bud:// 分享链接
sudo rose-bud status          # 查看运行状态
sudo rose-bud logs            # 查看实时日志
sudo rose-bud uninstall       # 卸载（加 --purge 连配置与证书一并清除）
```
