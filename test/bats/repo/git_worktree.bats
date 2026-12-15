#!/usr/bin/env bats

setup() {
  load test_helper
}

@test "Git 在 worktree 與完整 clone 的 spec 容器內都能列出追蹤的 justfile" {
  [ -e "${VS_SRC}/.git" ] || skip "原始碼未附 Git 資料"
  local tracked
  tracked=$(git -C "${VS_SRC}" ls-files -- justfile 2>/dev/null) || vs_fail "git ls-files 結束碼為 $?"
  [ "${tracked}" = "justfile" ]
}
