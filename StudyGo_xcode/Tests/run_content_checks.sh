#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
check_dir=$(mktemp -d /tmp/studygo-content-check.XXXXXX)
trap 'rm -rf "$check_dir"' EXIT
cp Tests/LegacyStudyData.swift.fixture "$check_dir/Legacy.swift"
swiftc -parse-as-library "$check_dir/Legacy.swift" -o "$check_dir/create-legacy"
"$check_dir/create-legacy" "$check_dir/legacy.store"
swiftc -parse-as-library StudyGo/Auth/SupabaseConfig.swift StudyGo/Auth/AccountStore.swift StudyGo/Data/StudyData.swift StudyGo/Data/StudyContentStore.swift Tests/StudyContentChecks.swift -o "$check_dir/checks"
STUDYGO_LEGACY_FIXTURE="$check_dir/legacy.store" "$check_dir/checks"
