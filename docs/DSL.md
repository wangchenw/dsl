# 任务编排 YAML DSL 规范

本规范定义编排文件 `workflow.yml` 的结构。设计目标:用最少的语法表达
**串行 / 并行 / 条件分支 / 会话复用 / 多目标(SSH / WinRM / HTTP)**。

## 顶层结构

```yaml
version: "1.0"          # DSL 版本
name: <string>          # 工作流名(与 version 一起决定任务包文件名)
description: <string>   # 可选
vars: { ... }           # 全局变量 / 入参,运行时可覆盖
sessions: [ ... ]       # 会话声明(启动时统一建连)
defaults: { ... }       # 全局默认策略
nodes: [ ... ]          # 节点(DAG)
```

## sessions(会话)

工作流启动时统一创建并校验连通性(fail-fast),节点通过 `session:` 引用复用。

```yaml
sessions:
  - id: web01           # 会话唯一 ID
    type: ssh           # ssh | winrm | http
    host: 10.0.0.11
    port: 22            # 可选,默认按 type 取(ssh:22 / winrm:5985 / http:443)
    cred: ref:web01     # 引用凭证库 ID,绝不写明文
    via: bastion        # 可选:走跳板机(仅 ssh,ProxyJump)
    keepalive: 30s      # 可选:长连接保活

  - id: win01
    type: winrm
    host: 10.0.0.31
    transport: ntlm     # basic | ntlm | kerberos
    cred: ref:win01

  - id: payapi
    type: http
    base_url: https://api.internal.local
    cred: ref:payapi    # 注入到 Authorization 头
```

## 凭证引用

`cred: ref:<id>` 指向凭证库(`credentials.yml`)中的条目。凭证库结构见
`examples/bundles/deploy-and-check/credentials.yml`。支持:

- `method: password`:`username` + `password`
- `method: key`:`username` + `private_key_file` (+ 可选 `passphrase`)
- `method: token`(http):`token` 注入 `Authorization: Bearer`

## nodes(节点 / DAG)

通用字段:

```yaml
- id: <string>          # 节点唯一 ID
  type: <node-type>     # 见下表
  needs: [<id>, ...]    # 依赖节点;为空=入口节点。无相互依赖的节点自动并行
  session: <session-id> # shell/upload/download/script/powershell 必填
  timeout: 120s         # 可选
  retries: 0            # 可选
  on_failure: abort     # abort | continue | goto:<node-id>
  capture: { ... }      # 把执行结果抓成变量,供下游/条件使用
```

### 节点类型

| type | 适用会话 | 说明 |
|---|---|---|
| `shell` | ssh | 在 Linux 上执行命令/脚本 |
| `powershell` | winrm | 在 Windows 上执行 PowerShell |
| `upload` / `download` | ssh / winrm | 文件传输(SFTP / WinRM copy) |
| `script` | ssh / winrm | 引用 `scripts/` 内脚本上传并执行 |
| `http` | http | 调用 REST 接口 |
| `switch` | — | 条件分支 |
| `parallel` | — | 显式并行组(一般用 needs 自动并行即可) |
| `loop` | — | 对列表/范围循环 |
| `approval` | — | 人工审批卡点 |
| `sleep` / `set_var` | — | 等待 / 设置变量 |

### shell / powershell / script

```yaml
- id: deploy
  type: shell
  session: web01
  needs: [upload_pkg]
  script: |
    bash /tmp/deploy.sh {{ vars.release_tag }}
  capture:
    code: "{{ result.exit_code }}"
    out:  "{{ result.stdout }}"
```

`capture` 的完整能力见下方 “结果收集(capture)与条件判断”。

### upload / script(携带脚本)

```yaml
- id: upload_pkg
  type: upload
  session: web01
  src: scripts/deploy.sh     # 任务包内相对路径
  dest: /tmp/deploy.sh

- id: run_check
  type: script               # 自动上传后执行
  session: win01
  src: scripts/healthcheck.ps1
```

### http

```yaml
- id: notify
  type: http
  session: payapi
  method: POST
  path: /v1/notify
  body: { msg: "deploy {{ vars.release_tag }} done" }
  expect: { status: 200 }    # 断言;不满足按 on_failure 处理
  capture:
    status: "{{ result.status }}"
```

### switch(条件分支)

`when` 用安全表达式,可读 `nodes.<id>.<capture变量>`、`vars.*`。
命中即 `goto` 对应节点,并剪枝其它分支;都不命中走 `default`。

```yaml
- id: gate
  type: switch
  needs: [health_web, migrate_db]
  cases:
    - when: "{{ nodes.health_web.code == 0 and nodes.migrate_db.code == 0 }}"
      goto: notify_ok
    - default: rollback
```

## 结果收集(capture)与条件判断

判断的唯一数据来源是每个节点执行后生成的 `result` 对象。`capture` 负责把
`result` 里需要的东西**抽取 + 解析**成命名变量,存入 `nodes.<id>.<name>`,
供下游 `switch` / 模板读取。

### result 对象字段

| 字段 | 说明 |
|---|---|
| `result.exit_code` | 退出码(shell/powershell/script) |
| `result.status` | `success` / `failed` / `timeout` / `skipped` |
| `result.stdout` / `result.stderr` | 标准输出 / 标准错误(原始文本) |
| `result.duration` | 执行耗时 |
| `result.status_code` / `result.json` / `result.body` | HTTP 节点返回 |

### capture 两种写法

短写法(直接取值,适合退出码、整段输出):

```yaml
capture:
  code: "{{ result.exit_code }}"
  out:  "{{ result.stdout }}"
```

结构化写法(支持从 stdout/stderr/**结果文件** 提取,并做正则 / JSON 解析):

```yaml
capture:
  # 1) 命令行输出做正则提取(取第一个捕获组)
  version:
    from: stdout
    regex: "version=(\\S+)"
    default: "unknown"

  # 2) 标准错误里是否出现关键字(得到布尔值)
  has_error:
    from: stderr
    contains: "ERROR"

  # 3) 读取远端"生成的结果文件",按 JSON 解析后取字段
  deploy_ok:
    from: file:/tmp/deploy-result.json   # 引擎用同一会话(SFTP/WinRM)把文件拉回再解析
    as: json
    path: $.success                      # JSONPath
    default: false
```

`from` 取值:`exit_code` / `status` / `stdout` / `stderr` / `duration` / `file:<远端路径>`。
提取器:`regex`(取捕获组)、`contains`(布尔)、`as: json|text|int|bool` + `path`(JSONPath)、`default`(缺省值/解析失败兜底)。

### 三类信号怎么判断

```yaml
- id: gate
  type: switch
  needs: [deploy]
  cases:
    # 按"执行失败"判断(见下方注意事项)
    - when: "{{ nodes.deploy.status == 'failed' }}"
      goto: rollback
    # 按"命令行输出"判断
    - when: "{{ nodes.deploy.version != vars.release_tag }}"
      goto: rollback
    # 按"结果文件内容"判断
    - when: "{{ nodes.deploy.deploy_ok == true }}"
      goto: notify_ok
    - default: rollback
```

### 重要:基于"执行失败"做分支的前提

默认 `on_failure: abort`,节点一旦失败会**直接中止整个工作流,根本走不到 switch**。
若要把"失败"当作分支条件,必须让该节点 `on_failure: continue`,它才会记录
`status: failed` / 非 0 `exit_code` 并继续,下游 switch 才收得到:

```yaml
- id: deploy
  type: shell
  session: web01
  on_failure: continue        # 关键:失败也不中止,交给 switch 决策
  script: bash /tmp/deploy.sh {{ vars.release_tag }}
  capture:
    code: "{{ result.exit_code }}"
```

### 收集结果文件回内网(可选)

若只是判断,用上面的 `from: file:` 即可(读完即用,不落地)。
若还想把结果文件**带回**作为执行报告的一部分,用 `download` 节点:

```yaml
- id: collect
  type: download
  session: web01
  needs: [deploy]
  src: /tmp/deploy-result.json
  dest: artifacts/deploy-result.json   # 进执行端产物目录,随报告回传
```

## defaults(全局默认)

```yaml
defaults:
  on_failure: abort
  retries: 0
  timeout: 120s
  max_concurrency: 5     # 并行节点数上限
```

## 表达式与变量作用域

- 模板语法 `{{ ... }}`(Jinja2 风格)。
- 可访问:`vars.*`(全局变量)、`nodes.<id>.*`(上游 `capture` 出来的变量)、
  `result.*`(当前节点执行结果,字段见“结果收集”一节)。
- 可用辅助:比较运算、`and`/`or`/`not`、`contains`、正则 `matches(x, "pattern")`、
  数值转换 `int(x)`。表达式经安全求值(simpleeval),不执行任意代码。
- 编排端会**静态检查**:
  - 条件/模板引用的 `nodes.<id>` 必须是该节点的上游且确有对应 capture 变量;
  - 若 `switch` 的某个 case 判断 `status == 'failed'` 或 `exit_code != 0`,
    会校验上游节点是否设了 `on_failure: continue`,否则给出告警(失败会先中止,分支永不触发)。
