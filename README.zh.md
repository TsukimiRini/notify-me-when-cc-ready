# call-me-when-cc-ready

每次 Claude Code 跑完一轮任务，就推一条通知到你手机，再由华为手表镜像出来——
跨设备、跨 session、统一一个频道。

整体链路刻意做得很轻：

```
Claude Code Stop hook ──► notify.ps1 / notify.sh ──► ntfy.sh ──► 手机 App ──► 华为手表（镜像）
```

不需要后端，不需要账号。手机端 ntfy App 收到推送后，华为运动健康会把这条系统通知
镜像到手表上，跟普通 App 通知一样。

---

## 1. 起一个 topic 名

`ntfy.sh` 的 topic 本质就是 URL 路径，**谁知道名字，谁就能收 / 发**——所以名字本身
就是你的密码。请用一个长随机串，例如：

```
cc-ready-7f3a9b2e8c1d4a5e
```

随便用什么生成都行（`openssl rand -hex 8`、密码管理器都可以）。

## 2. 配置脚本

```powershell
copy config.example.json config.json
# 编辑 config.json，把 topic 换成你自己的
```

也可以不写文件，直接设环境变量 `NTFY_TOPIC`——脚本优先读环境变量，再读文件。
适合不同机器走不同 topic 的场景。

## 3. 手机装 App 并订阅

1. 手机装 **ntfy** App——Android **优先用 F-Droid 版或 GitHub 直接发的 APK**
   （https://github.com/binwiederhier/ntfy-android/releases），不要 Play Store 版。
   Play Store 版走 Firebase（FCM），延迟以秒计；国内 / 华为手机（无 GMS）基本不工作。
   iOS：App Store。
2. 打开 App，点 "Subscribe to topic"，填你的 topic 名，server 保持 `ntfy.sh`。
3. **打开 "Instant delivery"**，推送从"几秒甚至更久"变成"<1 秒"：
   - Settings → General → 打开 **"Instant delivery in doze mode"**（在 Doze 模式下
     即时投递）；
   - 长按你订阅的 topic → Settings → 打开 per-topic 的 **"Instant delivery"** 开关；
   - 打开后通知栏会一直挂一条 "ntfy is running"——这是常驻前台服务在维持 WebSocket
     长连接，**不要划掉**；
   - 切完后**强制关闭再重开 ntfy** 一次，让长连接重建；
   - 如果根本找不到 "Instant delivery" 这个选项，说明你装的就是 FCM 版，换 F-Droid /
     GitHub APK。
4. 推一条测试消息确认手机能收到（见下面"冒烟测试"）。

## 4. 让华为手表镜像通知

1. 用**华为运动健康**正常配对手表。
2. 进入 华为运动健康 → 设备 → 你的手表 → **消息通知**，打开开关，并确保 **ntfy**
   在允许列表里。
3. 在手机上给 ntfy 通知权限，并把 ntfy 加入电池优化白名单——否则息屏时
   Android 可能延迟甚至丢推送。

到这里，手机一响手表就响。

## 5. 配 Claude Code 的 Stop hook

打开 `~/.claude/settings.json`（不存在就新建），把 `hooks.example.json` 里对应平台
的块合并进去：

同一个脚本同时处理 `Stop`（任务结束）和 `Notification`（Claude 等权限/输入）两个
事件，靠 stdin 里的 `hook_event_name` 自己分支。

**Windows（PowerShell）：**

```json
{
  "hooks": {
    "Stop": [
      { "hooks": [ { "type": "command", "command": "powershell -NoProfile -ExecutionPolicy Bypass -File D:/Projects/call-me-when-cc-ready/notify.ps1" } ] }
    ],
    "Notification": [
      { "hooks": [ { "type": "command", "command": "powershell -NoProfile -ExecutionPolicy Bypass -File D:/Projects/call-me-when-cc-ready/notify.ps1" } ] }
    ]
  }
}
```

**macOS / Linux：**

```json
{
  "hooks": {
    "Stop": [
      { "hooks": [ { "type": "command", "command": "/absolute/path/to/call-me-when-cc-ready/notify.sh" } ] }
    ],
    "Notification": [
      { "hooks": [ { "type": "command", "command": "/absolute/path/to/call-me-when-cc-ready/notify.sh" } ] }
    ]
  }
}
```

Unix 平台记得 `chmod +x notify.sh`，并装好 `jq`（`brew install jq` /
`apt install jq`）。

改完之后重启正在跑的 Claude Code session 让新配置生效。

---

## 冒烟测试

往脚本里灌一段假的 Stop-hook payload：

**PowerShell：**

```powershell
'{}' | powershell -NoProfile -ExecutionPolicy Bypass -File .\notify.ps1
```

**Bash：**

```bash
echo '{}' | ./notify.sh
```

或者干脆绕开脚本直接打 ntfy，先把"手机 + 手表"这一段验通：

```bash
curl -d "hello from $(hostname)" https://ntfy.sh/<你的-topic>
```

---

## 通知长什么样

- **标题**：`[设备名] 项目目录名`，前面会带 emoji 标签——
  - 一个**按 session 哈希**出来的固定动物/物品图标（同一 session 永远一样，方便区
    分并行的 session）；
  - 如果是 `Notification` 事件还会再加一个 ⚠️。
- **正文**：
  - `Stop`：该 session 最后一条用户 prompt，截到 ~240 字；
  - `Notification`：Claude 自己抛出的提示文案（"Claude needs your permission to use
    Bash" 之类），并以 priority 4 推送，手表震感更强。
- **点击动作**：尝试打开项目目录（取决于手机端是否支持 `file://`）。

如果脚本拿不到 transcript（比如不是真实 Claude 触发的），正文回退到 `Task complete`。

---

## 隐私提醒

脚本写进标题和正文的内容会以**明文**经过公共的 ntfy.sh 服务器。**默认会带上最后一条
prompt**，如果你的 prompt 里可能包含敏感信息：

- 自建 ntfy（一行 docker：`docker run -p 80:80 binwiederhier/ntfy serve`），
  把 `config.json` 里的 `server` 改成你的地址；或者
- 改 `notify.ps1` / `notify.sh`，把 prompt 摘要那段去掉，只发 `Task complete`。

需要的话我可以直接给你切成"只发完成事件、不带任何 prompt 内容"的版本。

---

## 常见坑

- **手表不响但手机响**：华为运动健康 → 消息通知里没把 ntfy 勾上，或者手机给
  ntfy 的通知权限被关了。
- **息屏一段时间后才收到**：Android 厂商把 ntfy 后台杀了。把 ntfy 加入"受保护
  应用 / 电池优化白名单"。
- **Hook 没触发**：确认 `~/.claude/settings.json` 里 `hooks.Stop` 写法和上面
  一致；改完要重启 Claude Code session。
- **`stop_hook_active` 那行**：Claude 在 Stop hook 内继续工作时会再次触发
  Stop，并带上这个标志，脚本看到就直接退出，避免一个任务收到多条通知。
