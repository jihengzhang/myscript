# 本机家庭服务器部署记录

## 目标与边界

在 Ubuntu 22.04 工作站 `192.168.0.114` 上提供：

- HTTPS 只读发布仓库中的 `summary/` 静态知识库；不公开整个 Git 仓库。
- 复用本机已运行的 OpenSSH SFTP 上传、下载照片和视频，不再依赖单独的 Docker Hub SFTP 镜像。
- 通过带认证的 HTTPS 媒体目录查看图片、播放浏览器支持的视频格式。
- Web 容器端口只绑定到本机 LAN 地址 `192.168.0.114:443`；本方案不修改路由器。

媒体文件统一保存在 `/srv/myscript-media`。知识库主页和 `/media/` 都使用 HTTP Basic Auth（由于第 20 章含家庭网络细节，暂不匿名公开）。SFTP 复用已有 Linux SSH 账户与其密码或 SSH key；登录后切换到 `/srv/myscript-media`。Web 密码保存在本目录 `.env`（权限 `600`），不要提交或转发。SFTP 凭据不保存在项目文件中。

## 部署

从此目录执行：

```bash
./deploy.sh
```

脚本生成含 `www.bjmxai.com` SAN 的本地自签 HTTPS 证书和随机 Web 密码、写入密码哈希文件、校验 Compose 配置、拉取 Nginx 镜像并启动 Web 服务。SFTP 使用系统已有的 OpenSSH 服务。浏览器会提示自签证书不受信任；公网域名要获得无警告访问，仍需 DNS 指向本机公网入口并替换为受信任证书。

Docker daemon 已启用且容器使用 `restart: unless-stopped`；另提供 systemd unit 作为显式启动/停止入口。安装 unit 需要管理员权限：

```bash
./install-systemd-service.sh
```

检查开机状态：

```bash
systemctl is-enabled docker myscript-home-server.service
systemctl status myscript-home-server.service --no-pager
```

如果 Docker Hub 拉取镜像超时，脚本给 Docker Compose 客户端等待时间设置为 300 秒后重试部署。若仍报 registry 等待响应超时，这个变量无法延长 Docker daemon 自身访问 Docker Hub 的网络请求时间；应排查 daemon 的网络/DNS/代理或镜像源，而不是反复改 Compose 超时。

## 连接

- 知识库（LAN）：`https://192.168.0.114/`，Basic Auth 用户名 `media`
- 域名（DNS 配置后）：`https://www.bjmxai.com/`；需 Basic Auth
- 媒体网页：`https://www.bjmxai.com/media/`，Basic Auth 用户名 `media`；密码在 `.env` 的 `WEB_PASSWORD`
- SFTP：主机 `192.168.0.114`，端口 `22`，用户名为当前已有 SSH 用户（部署输出会显示）
- SFTP 客户端远程目录：`/srv/myscript-media`
- 媒体宿主机目录：`/srv/myscript-media`

从 SFTP 客户端（例如 FileZilla）选择协议 SFTP，使用该 SSH 账户原有的密码或私钥；首次连接需核对并接受 SSH 主机密钥指纹。播放视频可能受浏览器编解码器支持影响；MP4/H.264 兼容性通常较好。Nginx 静态文件服务支持 HTTP Range 请求。

## 常用运维

```bash
# 查看容器状态和端口
docker compose ps

# 查看 Web 日志
docker compose logs --tail=100 knowledge-web

# 重启 Web 服务
docker compose restart knowledge-web

# 停止服务（不删除媒体目录）
docker compose down

# 校验 HTTPS 服务健康状态
curl -kfsS https://192.168.0.114/health

# 媒体目录内容
du -sh /srv/myscript-media
```

## 执行日志

- 2026-12-24：确认系统为 Ubuntu 22.04.5、LAN 地址为 `192.168.0.114`；已有小智/ASR 容器继续运行，本次服务使用独立容器名和端口。
- 2026-12-24：初次拉取 `nginx` 镜像成功；拉取独立 SFTP 镜像时 Docker Hub 响应等待超时（约 31 秒）。设置 Compose 客户端等待时间为 300 秒仍不能改变 Docker daemon 的 registry 超时。首次创建 `/srv/myscript-media` 遇到权限问题；随后确认目录已存在且归当前用户所有。
- 2026-12-24：检查到系统 OpenSSH 正在监听 22 端口，且 `/etc/ssh/sshd_config` 已配置 SFTP 子系统；因此回退到复用 OpenSSH SFTP，避免再依赖 Docker Hub。Web 端口绑定 LAN IP，媒体网页增加 Basic Auth。
- 2026-12-24：Nginx 容器 `myscripts-knowledge-web` 已启动，发布 `192.168.0.114:8443 -> 443`；小智/ASR 容器未变更。
- 2026-12-24：验收通过：`/health` 返回 HTTP 200；知识库首页返回 HTTP 200；媒体目录未认证返回 HTTP 401，使用 `WEB_PASSWORD` 认证后返回 HTTP 200。
- 2026-12-24：发现并修复 `.htpasswd` 只对宿主机用户可读导致 Nginx worker 返回 HTTP 500 的问题；哈希文件现在对容器可读（0644），明文 Web 密码仍只保存在权限 0600 的 `.env`。
- 2026-12-24：SFTP 22 端口 SSH host-key 握手通过，系统配置包含 SFTP 子系统；未用自动化方式验证账户登录，因为当前无可用免密 SSH key，需由用户在 SFTP 客户端使用现有 SSH 凭据登录。媒体目录当前为空。
- 2026-12-24：为域名请求加入 Nginx 虚拟主机名与 SAN 自签证书；切换为标准 HTTPS 443 端口，并给主页启用 Basic Auth，避免匿名暴露第 20 章中的家庭网络信息。
- 2026-12-24：`www.bjmxai.com` 当前在本机 DNS 查询未解析，HTTP(S) 探测返回“Could not resolve host”。因此尚不能声称公网域名已可访问；需要域名 DNS A 记录、家庭网络两级 TCP/443 转发及受信任证书。
- 2026-12-24：Docker daemon 为 `enabled`，容器 restart policy 为 `unless-stopped`；另添加显式 systemd unit 与安装脚本。尝试非交互安装时 sudo 提示需要密码，因此专用 unit 尚未安装；由用户在本机运行 `./install-systemd-service.sh` 并输入 sudo 密码即可启用。Docker restart policy 仍提供 Docker daemon 启动后的自动拉起。
- 2026-12-24：更新容器端口为 LAN 地址 TCP 443；用 `curl --resolve` 在 DNS 尚未配置时验证 `www.bjmxai.com` 虚拟主机：未认证 HTTP 401、认证 HTTP 200；证书 SAN 主机名匹配。公网域名仍待 DNS、受信任证书和经审查的路由器转发。
