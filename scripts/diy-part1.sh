#!/bin/bash
# Description: OpenWrt DIY script part 1 (Before Update feeds)
set -e

# 1. 清理可能残留的旧版 dae / daed / daede
rm -rf package/openwrt-daede package/dae package/daed package/luci-app-daede

# 2. 拉取最新版 Aurora 磨砂主题与配置插件
rm -rf package/luci-theme-aurora package/luci-app-aurora-config
git clone --depth 1 https://github.com/eamonxg/luci-theme-aurora.git package/luci-theme-aurora
git clone --depth 1 https://github.com/eamonxg/luci-app-aurora-config.git package/luci-app-aurora-config
