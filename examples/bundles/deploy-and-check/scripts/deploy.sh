#!/usr/bin/env bash
# 示例部署脚本。第一个参数为 release tag;支持 --rollback。
set -euo pipefail

if [[ "${1:-}" == "--rollback" ]]; then
  echo "[deploy] rolling back to previous release"
  # TODO: 真实回滚逻辑
  exit 0
fi

RELEASE_TAG="${1:?usage: deploy.sh <release_tag>|--rollback}"
echo "[deploy] deploying release ${RELEASE_TAG}"
# TODO: 真实部署逻辑(拉取制品、切换软链、重启服务等)

# 供编排引擎做条件判断:命令行输出(version)+ 结果文件(deploy-result.json)
echo "deployed version=${RELEASE_TAG}"
cat > /tmp/deploy-result.json <<EOF
{"success": true, "version": "${RELEASE_TAG}"}
EOF
echo "[deploy] done"
