#!/usr/bin/env bash
# 这份 App 代码的「指纹」：ios/ 下每个文件的内容（不算 CHANGELOG.md：确认后再写更新说明不用重新编译）。
# 安装说明.md 也不算：公开仓库里没有它，算进去本机和云上的指纹就对不上（中文文件名要 quotepath=false 才认得出）。
# 试改测试（ios-test.yml）编好的安装包按它存，出包（ios.yml）按它找：一样就直接用，不再编译。
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
git -c core.quotepath=false ls-files -s -- ios | grep -v -e $'\tios/CHANGELOG.md$' -e $'\tios/安装说明.md$' -e $'\tios/snaps/' | git hash-object --stdin | cut -c1-16
