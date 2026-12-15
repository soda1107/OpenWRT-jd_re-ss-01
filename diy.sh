#!/bin/bash
# 编译前需先 sudo Scripts/Cores.sh toolchain 装 honk 交叉编译工具链

WRT_REPO='https://github.com/VIKINGYFY/immortalwrt'
WRT_BRANCH='owrt'

if [ -n "$1" ]; then
    filename=$(basename "$1")
    export WRT_CONFIG="${filename%.*}"
else
    export WRT_CONFIG="IPQ60XX-NOWIFI"
fi

if [ -n "$2" ]; then
    WRT_REPO="$2"
fi

export WRT_DIR=wrt
export GITHUB_WORKSPACE=$(pwd)
export WRT_DATE=$(TZ='Asia/Shanghai' date +"%y.%m.%d-%H.%M.%S")
export WRT_NAME='OWRT'
export WRT_SSID='OWRT'
export WRT_WORD='12345678'
export WRT_THEME='argon'
export WRT_IP='192.168.10.1'
export WRT_MARK='DaeWRT'
export CI_NAME='QCA-6.18-VIKINGYFY'
. $GITHUB_WORKSPACE/Scripts/function.sh

if [ ! -d "$WRT_DIR" ]; then
  git clone --depth=1 --single-branch --branch "$WRT_BRANCH" "$WRT_REPO" "$WRT_DIR"
  cd "$WRT_DIR"
else
  cd "$WRT_DIR"
  git remote set-url origin "$WRT_REPO"
  rm -rf feeds/*
  git clean -f
  git reset --hard
  git pull
fi
./scripts/feeds update -a && ./scripts/feeds install -a

cd package/
$GITHUB_WORKSPACE/Scripts/Packages.sh
$GITHUB_WORKSPACE/Scripts/Handles.sh
cd ..

prepare_config &&
  $GITHUB_WORKSPACE/Scripts/Settings.sh &&
  finish_config
