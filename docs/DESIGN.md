# 任务编排方案设计(编排端 + 任务包交付)

> 当前范围:**只做编排端 + 产出/交付任务包**。执行端(Executor)暂不实现,
> 但 DSL 与任务包格式必须完整、自包含,保证未来执行端可直接消费。

## 1. 背景与目标

- 在**内网**完成任务编排(设计场景、组织小任务、定义依赖与条件)。
- 编排产物为一个**自包含、可离线传递的任务包(task bundle)**。
- 任务包通过**人工审批通道 / U 盘等离线介质**送到外网,由后续执行端消费。
- 目标系统包含三类:
  - Linux 服务器(SSH)
  - Windows 服务器(WinRM / PowerShell)
  - REST API / HTTP 接口
- 规模:小(几十台机、单机执行端即可)。

## 2. 核心能力清单

| 能力 | 说明 |
|---|---|
| 串行 / 并行 | 节点用 `needs` 声明依赖,引擎按 DAG 拓扑分层,无依赖关系的同层节点并行 |
| 条件分支 | `switch` 节点根据上游节点输出(`capture` 的变量)决定走向 |
| 会话复用 | 工作流启动时按 `sessions:` 统一建连,节点通过 `session:` 引用复用 |
| 多目标 | 会话/节点类型覆盖 SSH、WinRM、HTTP |
| 凭证隔离 | 编排文件只引用凭证 ID,明文凭证加密后单独放入任务包 |
| 脚本携带 | 上传的脚本/制品随包携带,带哈希校验 |
| 可校验 | 任务包带 manifest + 签名,执行端可验证完整性与来源 |

## 3. 编排端职责

编排端是本期唯一要实现的部分,职责:

1. **编辑**:提供 YAML 编写(可选 Web 编辑器),给出 schema 校验与友好报错。
2. **校验(compile)**:
   - YAML schema 校验(字段、类型、枚举)。
   - DAG 校验:`needs` 引用存在性、**环检测**、`session`/`cred`/脚本引用存在性。
   - 条件表达式静态检查(引用的变量是否来自上游 `capture`)。
3. **打包(bundle)**:把 `workflow.yml` + `scripts/` + 加密凭证 + `manifest.json` + 签名打成 tar.gz。
4. **加密**:用外网执行端公钥加密凭证(age/sops),编排端不持有私钥,保证泄漏也解不开。
5. **签名**:对整包签名,防篡改、来源可信。
6. **交付**:导出任务包文件,走人工/离线介质传递。
7. **版本管理**:任务包带 `name + version`,可追溯、可回滚。

## 4. 任务包结构

```
bundle-<name>-<version>.tar.gz
├── manifest.json        # 元信息:name/version/创建时间/文件哈希/目标摘要/签名算法
├── workflow.yml         # 编排定义(明文,不含任何敏感信息)
├── scripts/             # 携带的脚本/制品
│   ├── deploy.sh
│   └── healthcheck.ps1
├── secrets.enc          # 加密后的凭证(执行端私钥解密)
└── bundle.sig           # 整包签名
```

设计原则:
- **自包含**:执行端拿到包即可运行,不回连内网取任何东西。
- **明文无密**:`workflow.yml` 绝不含口令/密钥,只含 `cred: ref:<id>` 引用。
- **可校验**:`manifest.json` 记录每个文件的 SHA-256,执行端逐一比对。

## 5. 凭证与脚本

- **凭证库**(编排时输入):`credentials.yml`,声明每个会话用口令还是密钥。
  - 编排端仅作为输入,打包时立即加密成 `secrets.enc`,不在包内留明文。
  - 推荐 `sops + age`:离线非对称加密,适配内外网隔离。
- **脚本**:放 `scripts/`,`upload` / `script` 节点引用;打包时记录哈希进 manifest。

## 6. 技术选型(编排端)

| 关注点 | 选型 |
|---|---|
| 语言 | Python 3.11+ |
| Schema 校验 | pydantic v2 |
| YAML | ruamel.yaml / PyYAML |
| DAG / 环检测 | networkx |
| 条件表达式静态检查 | jinja2 + simpleeval |
| 凭证加密 | sops + age |
| 包签名 | minisign / GPG |
| CLI | typer(`orch validate` / `orch build` / `orch ls`) |

## 7. 后续(执行端,暂不实现)

为未来执行端预留的约定,本期只需保证 DSL/任务包能表达:
- 会话池:启动建连(fail-fast)、节点复用、结束统一关闭(SSH 用 asyncssh,WinRM 用 pywinrm)。
- DAG 调度:拓扑分层 + 并发上限 + 条件剪枝。
- 状态持久化:SQLite,支持断点续跑。
- 执行报告:日志 + 节点状态汇总,回传内网。
