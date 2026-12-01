#!/bin/bash

wait_for_file() {
    local file="$1" i=0
    while [[ ! -f "$file" && "$i" -lt 100 ]]; do
        sleep 0.05
        i=$((i + 1))
    done
    [[ -f "$file" ]]
}

test_active_lock_cannot_be_reaped_by_ttl() {
    local d base ready holder status
    d=$(new_case_dir)
    base="$d/locks"
    ready="$d/ready"
    DEPLOY_LOCK_DIR="$base" PROJECT=lock-test DEPLOY_LOCK_TTL=0 \
        bash -c 'source "$1"; acquire_lock; touch "$2"; sleep 3' _ \
        "$TEST_ROOT/scripts/_lock.sh" "$ready" &
    holder=$!
    wait_for_file "$ready" || { kill "$holder" 2>/dev/null || true; fail "holder never acquired lock"; }
    set +e
    DEPLOY_LOCK_DIR="$base" PROJECT=lock-test DEPLOY_LOCK_TTL=0 \
        bash -c 'source "$1"; acquire_lock' _ "$TEST_ROOT/scripts/_lock.sh" >/dev/null 2>&1
    status=$?
    set -e
    kill "$holder" 2>/dev/null || true
    wait "$holder" 2>/dev/null || true
    assert_ne 0 "$status" "active lock was reaped merely because TTL elapsed"
}

test_dead_owner_lock_is_recoverable() {
    local d base status
    d=$(new_case_dir)
    base="$d/locks"
    DEPLOY_LOCK_DIR="$base" PROJECT=dead-test DEPLOY_LOCK_TTL=0 \
        bash -c 'source "$1"; acquire_lock; trap - EXIT' _ "$TEST_ROOT/scripts/_lock.sh"
    set +e
    DEPLOY_LOCK_DIR="$base" PROJECT=dead-test DEPLOY_LOCK_TTL=0 \
        bash -c 'source "$1"; acquire_lock; release_lock' _ "$TEST_ROOT/scripts/_lock.sh" >/dev/null 2>&1
    status=$?
    set -e
    assert_eq 0 "$status" "lock owned by a dead process was not recovered"
}

test_plan_does_not_hold_lock() {
    # plan 阶段只读检查，不占用锁（治本：避免僵尸锁）
    local d base
    d=$(new_case_dir); base="$d/locks"
    DEPLOY_LOCK_DIR="$base" PROJECT=planlock GATEO_PLAN_SKIP_PRECHECK=1 \
        GATEO_PLAN_DIR="$d/plans" GATEO_ENV=test \
        GATEO_PLAN_SKIP_LOCK=1 \
        bash "$TEST_ROOT/scripts/gateo-plan.sh" backend >/dev/null 2>&1 || true
    [[ ! -d "$base/planlock" ]] || fail "plan must not hold a lock"
}

test_apply_lock_is_exclusive() {
    local d base out status
    d=$(new_case_dir); base="$d/locks"
    DEPLOY_LOCK_DIR="$base" PROJECT=applylock DEPLOY_LOCK_TTL=600 \
        bash -c 'source "$1"; acquire_lock; touch "$2"; sleep 3' _ \
        "$TEST_ROOT/scripts/_lock.sh" "$base/ready" >/dev/null 2>&1 &
    local holder=$!
    wait_for_file "$base/ready" || { kill "$holder" 2>/dev/null || true; fail "first apply never acquired lock"; }
    set +e
    out=$(DEPLOY_LOCK_DIR="$base" PROJECT=applylock DEPLOY_LOCK_TTL=600 \
        bash -c 'source "$1"; acquire_lock' _ \
        "$TEST_ROOT/scripts/_lock.sh" 2>&1)
    status=$?
    set -e
    [[ "$status" -ne 0 ]] || fail "concurrent apply lock was wrongly acquired"
    assert_contains "$out" "拒绝并发发版" "no rejection message for concurrent apply"
    kill "$holder" 2>/dev/null || true
}

run_case 'lock: active owner cannot be evicted by TTL' test_active_lock_cannot_be_reaped_by_ttl
run_case 'lock: dead owner can be recovered safely' test_dead_owner_lock_is_recoverable
run_case 'lock: plan does not hold lock' test_plan_does_not_hold_lock
run_case 'lock: apply is exclusive' test_apply_lock_is_exclusive

