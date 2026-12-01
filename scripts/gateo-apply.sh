#!/bin/bash
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck disable=SC1091
source "$SCRIPT_DIR/_approval.sh"

PLAN_FILE=${1:-}
PLAN_ID=${2:-}
if [[ -z "$PLAN_FILE" || -z "$PLAN_ID" ]]; then
    echo "用法: gateo-apply.sh <计划文件> <用户确认的计划ID>"
    exit 2
fi
gateo_load_plan "$PLAN_FILE" "$PLAN_ID"

export GATEO_APPROVED_PLAN_FILE="$PLAN_FILE"
export GATEO_APPROVED_PLAN_ID="$PLAN_ID"
[[ -n "${GATEO_PLAN_PROJECT:-}" ]] && export PROJECT="$GATEO_PLAN_PROJECT"

# ---- 单写者锁：apply 阶段统一取锁，所有 deploy 脚本共享 ----
# 唯一取锁点，EXIT trap 保证任何路径（成功/失败/中断）都释放。
# 不能用 exec：exec 会替换进程使本脚本的 trap 失效，故改为子进程调用。
LOCK_LIB="$SCRIPT_DIR/_lock.sh"
[[ -f "$LOCK_LIB" ]] || { echo "❌ 缺少 _lock.sh，拒绝发版"; exit 2; }
# shellcheck disable=SC1090
source "$LOCK_LIB"
if ! acquire_lock; then exit 1; fi
# 子进程需继承 nonce 以通过 deploy-backend.sh 的 verify_lock 复核
export LOCK_NONCE="$LOCK_NONCE"
echo "🔒 apply 已取得发版锁: $LOCK_DIR"

case "$GATEO_PLAN_KIND" in
    backend) bash "$SCRIPT_DIR/deploy-backend.sh" ;;
    frontend) bash "$SCRIPT_DIR/deploy-frontend.sh" "$GATEO_PLAN_TARGET" ;;
    *) echo "❌ 未知计划类型: $GATEO_PLAN_KIND"; exit 2 ;;
esac
