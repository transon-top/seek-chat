# 输入区技能（`/` 技能菜单）

状态：已实现 · 最后核对：2026-12-14
适用：SeekChat `0.5.0+1` · 数据库 `schemaVersion 3` · 归档格式 `3`

## 1. 范围与入口

用户自定义技能（Skill）库、设置页管理、输入框 `/` 技能菜单、输入框与用户
消息中的 Skill Token（`/name`）高亮、原子删除，以及请求侧技能正文展开与
Skill Snapshot 落库。不同步、不内置技能、不做可执行脚本型技能。

入口：

- 设置 → 个性化 → 技能：技能列表、新建、编辑、删除。
- 聊天输入框输入 `/`：技能菜单；右上角设置按钮直达技能列表页。
- 用户消息气泡与编辑历史提问：已知 `/name` 高亮、编辑框整段删除。

## 2. 技能库与设置

### 2.1 数据与校验

- 字段：`id`、`name`、`description`、`instruction`（名称 / 描述 / 指令）。
- `name`：1–32 字符，仅小写 ASCII 字母、数字与 `-`，不能以 `-` 开头或结尾；
  不得为保留名（`settings`、`new`、`clear`、`help`、`exit`）；名称唯一
  （大小写不敏感；存储本身为小写）。保存时去除首尾空白。
- `description`：必填，去空白后 1–200 字符。
- `instruction`：必填，去空白后 1–8000 字符；支持多行；不解析 Markdown。
- 空技能库不内置任何技能，列表页显示空态与「新建技能」入口。

### 2.2 页面与路由

- 设置根页「应用」组新增「个性化」入口。
- 个性化页当前只有「技能」一行。
- 技能列表页：按名称字母序展示 `name` 与 `description`；点击行进入编辑页；
  非空时有「新建技能」按钮。
- 新建 / 编辑页：名称、描述、指令三个输入框；名称实时校验格式、长度、保留名
  与重名（编辑自身不冲突）；描述与指令实时校验必填与上限；不合法时禁用保存。
- 删除只在编辑页提供，经确认弹窗后生效；确认文案说明已发送消息的技能快照
  仍会保留。保存或删除后返回列表并即时刷新。
- 保存、编辑、删除即时写入 `SharedPreferences` 键 `skills.library`，结构为
  `{"v":1,"skills":[{"id","name","description","instruction","createdAt","updatedAt"}]}`；
  时间戳为 epoch 毫秒。损坏、未知版本或结构错误整体降级为空列表；单条损坏
  或重名条目跳过。
- 技能属于设置：重启保留；历史导入（覆盖会话与附件）保留；清除本地会话与
  附件保留；删除全部对话保留。

## 3. `/` 技能菜单

### 3.1 触发与过滤

- 输入框获得焦点、光标折叠且不在 IME 组合输入中时，光标前的文本满足：
  `/` 位于行首或前一字符不是 `[A-Za-z0-9_/]`，`/` 与光标之间只含
  `[a-z0-9-]` 且长度不超过 31，光标后一字符不是 `[A-Za-z0-9_-]`。
- 菜单覆盖在消息区底部、紧贴输入卡上沿（消息区 `Stack` 内）；键盘弹出时随
  layout resize 上移，不被键盘遮挡；限高 280 或消息区可用高度减 16（取较小），
  超出内部滚动。
- 输入继续变化实时过滤：名称前缀优先，其次名称包含，再次描述包含
  （大小写不敏感）；同分按名称排序；空查询按名称排序。
- 无技能显示「还没有技能」+「去创建」（跳新建技能页）；有技能但无匹配显示
  「没有匹配的技能」。
- 右上角设置按钮直达技能列表页；返回后保留输入内容与焦点，菜单按当前查询
  重新显示。
- 与附件面板互斥：面板展开时不显示菜单。
- 关闭条件：点击菜单外区域（输入框失焦）、Android 返回键、Esc、输入触发条件
  消失（如插入后的尾随空格）、发送清空输入后、切换到设置页期间。Esc 关闭后，
  在同一 `/` 查询上继续输入保持关闭；删除 `/` 或输入新的 `/` 后才可再次弹出。点菜单
  外区域仅在菜单打开时使输入框失焦。

### 3.2 插入与键盘

- 点击菜单项或硬件键盘 Enter：把 `/` 到光标之间的查询替换为 `/name `（带
  一个尾随空格），光标位于空格之后；不发送、不收起键盘。
- 菜单项展示 `/name` 与描述；语义标签包含名称与描述，`button = true`；
  选中项带 `selected` 语义。
- 硬件键盘上下键移动选中项并循环，回车确认，Esc 关闭；选中项超出视口时
  列表内滚动到可见。
- 点菜单项不使输入框失焦（与输入框共享 `TextFieldTapRegion` 分组）。

## 4. Skill Token 语法与展示

- 语法：`/` + 名称；边界与菜单查询一致（前一字符不是 `[A-Za-z0-9_/]`，后一
  字符不是 `[A-Za-z0-9_/-]`）；名称为合法小写名称且不作尾随 `-`。因此
  `http://x`、`src/foo`、`/a/b`、`/Upper`、`/foo_`、`/foo-` 不构成 token。
- 仅**已知**技能名（当前技能库存在）在输入框、编辑框与用户消息气泡中高亮：
  主题主色文字 + 主色 12% 底色，只改颜色与底色，不改变字号、字重、行高，
  纯文本与原文逐字符一致；复制、选择、导出仍得到原文。
- 未知或已删除技能名按普通文本展示，不高亮、不整段删除、不展开。
- 输入框与编辑框在 IME 组合输入期间回退默认 span，不高亮、不原子删除，不
  破坏 composing 下划线。
- 退格：光标紧贴已知 token 末尾时，一次退格删除整个 token，光标移到 token
  起点；其余情况（token 中间、前向 Delete、选区替换、粘贴、剪切、删词、
  IME 组合、多字符删除、删除 token 后续非紧贴字符）按平台默认行为。
- Undo：一次撤销恢复整段 token；值层面无法区分「撤销刚在 token 末尾输入的
  字符」与退格，按整段删除处理（已知限制）。
- 用户消息气泡的复制按钮、`SelectionArea` 复制均得到原始 `/name` 文本；
  编辑历史提问的输入框使用与主输入框相同的控制器与 formatter。
- 语音转写插入含 `/name` 的文本不触发菜单（输入框已失焦），但发送时仍按
  token 解析展开。

## 5. 请求注入与 Skill Snapshot

### 5.1 注入格式

- 界面与数据库只存 `/name` 原文；技能正文只在构造请求时临时拼接，不写回
  `messages.text`、不进入 `blocks`、不在消息气泡展示。
- 对每条进入请求的 user 消息（历史轮次与本轮），解析其 `/name` token：
  按首次出现顺序、同名去重、跳过未知技能与空正文；只展开快照中存在的条目。
- 展开文本放在用户原文之前，单字符串并入既有 user 文本（有附件时仍在文件块
  之后的一个文本块）：

```text
<skills>
These are the skill instructions the user selected for this message; if they conflict with an explicit request in the user message, follow the user message.
<skill name="name">
instruction
</skill>
</skills>

原始用户文本（保留 /name token）
```

- 不递归展开技能正文里的 `/name`；不跨轮去重（每条含 token 的用户消息各自
  展开）；不改固定 `system`、不写 `latest_reminder`、不新增消息角色。
- 快照缺失、损坏、未知版本或没有匹配 token 时原样发送用户文本；不自动重试、
  不静默截断；服务端错误沿用正常错误展示与重试路径。

### 5.2 快照结构与落库

- 存放在 `messages` 表新列 `skill_snapshot`（可空 TEXT）；schema version 3
  由 v2 显式 `ALTER TABLE messages ADD COLUMN skill_snapshot TEXT NULL` 迁移，
  旧行为 `NULL`。读取时 `NULL`、损坏或未知版本一律视为无快照。
- 内容：`{"v":1,"skills":[{"name","instruction"}]}`；顺序即展开顺序，同名已
  去重，不存 description、用户原文与包装文本。
- 写入时机：附件补齐后、请求发出前；与 `latest_reminder` 相同，但两者语义
  独立：
  - 发送：从当前技能库解析本轮 token，写入新回复行。
  - 续写：复用原回复快照；缺失则原文发送，不重新解析。
  - 附件上传失败重试：原回复已有快照则复用；此前上传失败尚未解析快照时，
    重试解析当前技能库并写入。
  - 重新生成：复制原回复快照（即使技能已被编辑或删除）；`latest_reminder`
    仍按新请求刷新。
  - 编辑提问：新文本中仍存在的 token 复用原回复快照条目；新增 token 从当前
    技能库解析；已删除的 token 丢弃；全部无条目时不写快照。
- 历史轮次按各自 assistant 回复的快照展开，不使用当前技能库重解析；切换
  版本后展开结果跟随选中回复的快照。
- 历史归档导出丢弃 `skill_snapshot`（与 `latest_reminder` 一致），导入后为
  `NULL`，按原文重放；技能库本身不随归档导入导出，导入后保留本机技能。

## 6. 边界与错误

- 技能库 JSON 损坏 → 空列表；单条损坏/重名 → 跳过该条。
- 名称非法 / 重名 / 保留名 / 超长 / 描述或指令为空或超长 → 阻止保存并显示
  具体原因。
- `/` 在 URL、路径、单词内部、选区或 IME 组合中不触发菜单。
- 未知 token 保持原文，不高亮、不展开、不报错。
- 快照损坏或指令为空 → 该条跳过；全部无效按原文发送。

## 7. 持久化与兼容性

- `SharedPreferences` `skills.library`：版本化技能库 JSON。
- `messages.skill_snapshot`：可空 JSON 列，schema 3 新增。
- 历史归档格式仍为 3，不写入技能库与技能快照。

## 8. 已知限制

- 不支持技能改名别名、版本历史、云同步、多文件资源包或可执行工具。
- 不支持 `$ARGUMENTS` 等参数占位符。
- 撤销「刚在 token 末尾输入的字符」会整段删除 token。
- 会话标题生成与技能正文共用同一次请求，标题可能受技能正文影响。
- 技能正文触发内容安全审核时按普通 `contentRejected` 错误展示，不单独提示。
- 会话搜索只匹配消息原文中的 `/name`，不索引快照正文。

## 9. 验证

- `test/shared/models/skill_test.dart`：名称 / 描述 / 指令校验与 token 解析边界。
- `test/shared/models/skill_snapshot_test.dart`：快照解析、编辑合并、展开与损坏降级。
- `test/shared/prefs/skills_store_test.dart`：持久化、损坏降级与增删改。
- `test/features/settings/settings_skills_test.dart`：设置路由、空态、CRUD、校验与删除确认。
- `test/features/chat/skill_input_test.dart`：菜单查询、过滤、高亮 span、IME 与删除矩阵。
- `test/features/chat/skills_ui_test.dart`：菜单触发、过滤、插入、关闭、键盘、设置往返与发送。
- `test/features/chat/skill_tokens_view_test.dart`：气泡高亮、未知 token、复制与编辑框。
- `test/shared/api/request_test.dart`：当前轮 / 历史轮展开、文件块顺序与降级。
- `test/features/chat/chat_controller_test.dart`：发送、续写、重试、重新生成与编辑的快照。
- `test/shared/data/database_migration_test.dart`：schema 2 → 3 迁移。

## 相关文档

- [输入区与附件](composer-attachments.md)
- [聊天与回复](../chat/replies.md)
- [消息渲染](../chat/rendering.md)
- [设置与用户元信息](../settings/settings-metadata.md)
- [历史导入导出](../settings/history-archive.md)
- [`GLOSSARY.md`](../../../GLOSSARY.md)：Skill、Skill Token、Skill Menu、Skill Snapshot
