# 示例任务包:deploy-and-check

这是一个**完整的任务包样例**,演示编排端产物的目录结构与 DSL 用法。

## 它演示了什么

- **多目标**:Linux(SSH,走跳板)、Windows(WinRM)、REST API(HTTP)。
- **串行**:`upload_pkg → deploy`(用 `needs` 表达依赖)。
- **并行**:`health_web` 与 `check_win` 都只依赖 `deploy`、彼此无依赖,引擎自动并行。
- **条件分支**:`gate` 根据两侧检查结果决定 `notify_ok` 还是 `rollback`。
- **会话复用**:`sessions:` 在启动时统一建连,节点用 `session:` 引用同一连接。
- **凭证隔离**:`workflow.yml` 只写 `cred: ref:<id>`,明文在 `credentials.yml`,
  打包时加密为 `secrets.enc`,包内不留明文。

## 目录结构

```
deploy-and-check/
├── workflow.yml         # 编排定义(明文,不含敏感信息)
├── credentials.yml      # 凭证输入(打包时加密成 secrets.enc 后删除明文)
├── manifest.json        # 任务包清单(文件哈希、目标摘要、加密/签名信息)
├── scripts/
│   ├── deploy.sh        # Linux 部署脚本
│   └── healthcheck.ps1  # Windows 健康检查脚本
└── README.md
```

## 打包流程(编排端,概念示意)

1. `orch validate workflow.yml` —— schema + DAG 环检测 + 引用校验。
2. 用外网执行端公钥把 `credentials.yml` 加密为 `secrets.enc`(sops + age)。
3. 计算各文件 SHA-256 写入 `manifest.json`。
4. 打 tar.gz,并对整包签名生成 `bundle.sig`。
5. 导出 `bundle-deploy-and-check-1.0.0.tar.gz`,走人工/离线介质送至外网。

DSL 完整字段说明见 `docs/DSL.md`,整体方案见 `docs/DESIGN.md`。
