#!/bin/bash
# Description: OpenWrt DIY script part 2 (After Install feeds)
set -e

# 1. 卸载 feeds 中可能存在的 dae/daed/openclash/adguardhome 冲突包
./scripts/feeds uninstall dae daed luci-app-dae luci-app-daed luci-app-daede \
    openclash luci-app-openclash adguardhome luci-app-adguardhome 2>/dev/null || true

# 2. 修复 Aurora 主题 luci.mk 路径及 npm 依赖冲突
ln -sf "$(pwd)/feeds/luci/luci.mk" "$(pwd)/luci.mk"
ln -sf "$(pwd)/feeds/luci/luci.mk" "$(pwd)/package/luci.mk"
sed -i 's|\.\./\.\./luci\.mk|\$(TOPDIR)/feeds/luci/luci.mk|g' package/luci-theme-aurora/Makefile 2>/dev/null || true
sed -i 's|\.\./\.\./luci\.mk|\$(TOPDIR)/feeds/luci/luci.mk|g' package/luci-app-aurora-config/Makefile 2>/dev/null || true
sed -i 's/npm install/npm install --legacy-peer-deps/g' package/luci-theme-aurora/Makefile 2>/dev/null || true

# 3. 锁定宿主机 LLVM 路径，消除 bpf.mk 的 /invalid 回退
sed -i 's|LLVM_PATH:=.*|LLVM_PATH:=/usr/bin|g' include/bpf.mk 2>/dev/null || true

# 4. 融合满血内核调优（低延迟抢占 + 默认 BBR/FQ + 原生 BTF + Honk 完整 eBPF/Netkit 要求）
KCONFIGS=$(ls target/linux/mediatek/filogic/config-* 2>/dev/null || true)
for KCONFIG in $KCONFIGS; do
    [ -f "$KCONFIG" ] || continue
    echo ">>> 正在修补内核配置: $KCONFIG"

    # 关键：保留 cls_bpf/act_bpf/nft_queue/nfnetlink_queue 为独立 .ko 模块，避免与 Honk APK kmod 依赖冲突
    sed -i '/CONFIG_NET_CLS_BPF=/d; /CONFIG_NET_ACT_BPF=/d; /CONFIG_NFT_QUEUE=/d; /CONFIG_NETFILTER_NETLINK_QUEUE=/d' "$KCONFIG"

    # 4.1 桌面级低延迟抢占模型
    sed -i 's/CONFIG_PREEMPT_NONE=y/# CONFIG_PREEMPT_NONE is not set/g' "$KCONFIG"
    sed -i 's/CONFIG_PREEMPT_VOLUNTARY=y/# CONFIG_PREEMPT_VOLUNTARY is not set/g' "$KCONFIG"
    grep -qF "CONFIG_PREEMPT=y" "$KCONFIG" || echo "CONFIG_PREEMPT=y" >> "$KCONFIG"
    grep -qF "CONFIG_PREEMPTION=y" "$KCONFIG" || echo "CONFIG_PREEMPTION=y" >> "$KCONFIG"

    # 4.2 默认 TCP 拥塞控制锁定 BBR
    sed -i 's/CONFIG_DEFAULT_CUBIC=y/# CONFIG_DEFAULT_CUBIC is not set/g' "$KCONFIG"
    sed -i 's/CONFIG_DEFAULT_TCP_CONG="cubic"/CONFIG_DEFAULT_TCP_CONG="bbr"/g' "$KCONFIG"
    for cfg in "CONFIG_TCP_CONG_ADVANCED=y" "CONFIG_TCP_CONG_BBR=y" "CONFIG_DEFAULT_BBR=y" 'CONFIG_DEFAULT_TCP_CONG="bbr"'; do
        sed -i "s|# ${cfg} is not set||g" "$KCONFIG"
        grep -qF "${cfg}" "$KCONFIG" || echo "${cfg}" >> "$KCONFIG"
    done

    # 4.3 默认队列调度器锁定 FQ
    sed -i 's/CONFIG_DEFAULT_FQ_CODEL=y/# CONFIG_DEFAULT_FQ_CODEL is not set/g' "$KCONFIG"
    sed -i 's/CONFIG_DEFAULT_PFIFO_FAST=y/# CONFIG_DEFAULT_PFIFO_FAST is not set/g' "$KCONFIG"
    sed -i 's/CONFIG_DEFAULT_NET_SCH="fq_codel"/CONFIG_DEFAULT_NET_SCH="fq"/g' "$KCONFIG"
    sed -i 's/CONFIG_DEFAULT_NET_SCH="pfifo_fast"/CONFIG_DEFAULT_NET_SCH="fq"/g' "$KCONFIG"
    for cfg in "CONFIG_NET_SCH_FQ=y" "CONFIG_NET_SCH_DEFAULT=y" "CONFIG_DEFAULT_FQ=y" 'CONFIG_DEFAULT_NET_SCH="fq"'; do
        sed -i "s|# ${cfg} is not set||g" "$KCONFIG"
        grep -qF "${cfg}" "$KCONFIG" || echo "${cfg}" >> "$KCONFIG"
    done

    # 4.4 内核原生 BTF 与 eBPF JIT（不引入 IKHEADERS，节省空间）
    sed -i 's/CONFIG_DEBUG_INFO_REDUCED=y/# CONFIG_DEBUG_INFO_REDUCED is not set/g' "$KCONFIG"
    sed -i 's/CONFIG_DEBUG_INFO_SPLIT=y/# CONFIG_DEBUG_INFO_SPLIT is not set/g' "$KCONFIG"
    for cfg in \
        "CONFIG_BPF" "CONFIG_BPF_SYSCALL" "CONFIG_BPF_JIT" \
        "CONFIG_DEBUG_INFO" "CONFIG_DEBUG_INFO_BTF" "CONFIG_DEBUG_INFO_BTF_MODULES" \
        "CONFIG_MODULE_ALLOW_BTF_MISMATCH"; do
        sed -i "s/# ${cfg} is not set//g" "$KCONFIG"
        grep -qF "${cfg}=y" "$KCONFIG" || echo "${cfg}=y" >> "$KCONFIG"
    done
    grep -qF "CONFIG_MODULE_SIG=n" "$KCONFIG" || echo "CONFIG_MODULE_SIG=n" >> "$KCONFIG"

    # 4.5 Honk 与 eBPF 事件追踪 / Ftrace / Kprobes
    for cfg in \
        "CONFIG_BPF_EVENTS" "CONFIG_BPF_STREAM_PARSER" "CONFIG_PERF_EVENTS" \
        "CONFIG_KPROBES" "CONFIG_KPROBE_EVENTS" \
        "CONFIG_TRACING" "CONFIG_FTRACE" "CONFIG_FUNCTION_TRACER" "CONFIG_DYNAMIC_FTRACE" \
        "CONFIG_GENERIC_TRACER" "CONFIG_KALLSYMS_ALL"; do
        sed -i "s/# ${cfg} is not set//g" "$KCONFIG"
        grep -qF "${cfg}=y" "$KCONFIG" || echo "${cfg}=y" >> "$KCONFIG"
    done

    # 4.6 XDP / Netkit / NetNS / cgroup BPF / Socket Diag / Netfilter
    for cfg in \
        "CONFIG_XDP_SOCKETS" \
        "CONFIG_IKCONFIG" "CONFIG_IKCONFIG_PROC" \
        "CONFIG_CGROUPS" "CONFIG_CGROUP_CPUACCT" "CONFIG_CGROUP_BPF" "CONFIG_SOCK_CGROUP_DATA" \
        "CONFIG_INET_DIAG" "CONFIG_INET_UDP_DIAG" "CONFIG_INET_DIAG_DESTROY" \
        "CONFIG_NET_SCHED" "CONFIG_NET_CLS_ACT" "CONFIG_NET_XGRESS" "CONFIG_NET_NS" "CONFIG_NETKIT" \
        "CONFIG_NF_CONNTRACK_MARK" "CONFIG_NFT_TPROXY" "CONFIG_NFT_SOCKET" "CONFIG_NFT_FIB"; do
        sed -i "s/# ${cfg} is not set//g" "$KCONFIG"
        grep -qF "${cfg}=y" "$KCONFIG" || echo "${cfg}=y" >> "$KCONFIG"
    done
done

# 5. 下载 kenzok8/openwrt-honk 对应版本 aarch64_cortex-a53 APK 安装包及签名公钥
echo "=== 正在从 kenzok8/openwrt-honk 下载 Honk 软件包 (${HONK_TAG:-latest}) ==="
rm -rf honk_apks
mkdir -p honk_apks files/usr/share/honk

if [ -n "${HONK_TAG:-}" ]; then
    gh release download "$HONK_TAG" -R kenzok8/openwrt-honk \
        --pattern "*aarch64_cortex-a53.apk" \
        --dir honk_apks --clobber
else
    gh release download -R kenzok8/openwrt-honk \
        --pattern "*aarch64_cortex-a53.apk" \
        --dir honk_apks --clobber
fi

for f in honk_apks/*-aarch64_cortex-a53.apk; do
    [ -f "$f" ] && mv -f "$f" "${f%-aarch64_cortex-a53.apk}.apk"
done

# 提前下载独立子源脚本与验签公钥，避免编译尾声受外部网络波动影响
curl -fsSL https://down.dllkids.xyz/openwrt-feed/openwrt-feed-setup.sh \
    -o files/usr/share/honk/openwrt-feed-setup.sh
chmod 755 files/usr/share/honk/openwrt-feed-setup.sh

curl -fsSL https://down.dllkids.xyz/openwrt-feed/keys/dllkids-feed.pub.pem \
    -o honk_apks/dllkids-feed.pub.pem

echo "=== 已规范化命名的 Honk APK 列表 ==="
ls -lh honk_apks/*.apk

# 6. 构建 rootfs 阶段 Honk 原生 APKv3 安装脚本（挂独立 Honk 子源，不污染官方源）
cat << 'EOF' > honk_apks/install_honk.sh
#!/bin/sh
set -e
TOPDIR="$1"
TARGET_DIR="$2"
APK_BIN="$3"

echo ">>> 正在生成 Honk 本地 APKv3 索引并执行原生安装..."
mkdir -p "$TARGET_DIR/etc/apk"
echo "aarch64_cortex-a53" > "$TARGET_DIR/etc/apk/arch"

cd "$TOPDIR/honk_apks"
ln -sfn . aarch64_cortex-a53
"$APK_BIN" mkndx --allow-untrusted --output packages.adb *.apk
cd "$TOPDIR"

REPO_ARGS="--repository $TOPDIR/honk_apks/packages.adb"
for adb in $(find "$TOPDIR/staging_dir/packages" "$TOPDIR/bin" -name "packages.adb" 2>/dev/null); do
    REPO_ARGS="$REPO_ARGS --repository $adb"
done

"$APK_BIN" --root "$TARGET_DIR" --arch aarch64_cortex-a53 \
    --repositories-file /dev/null $REPO_ARGS \
    --no-cache --no-logfile --preserve-env --allow-untrusted \
    add --no-scripts --force-overwrite "$TOPDIR"/honk_apks/*.apk || \
"$APK_BIN" --root "$TARGET_DIR" --arch aarch64_cortex-a53 \
    --repositories-file /dev/null $REPO_ARGS \
    --no-cache --no-logfile --preserve-env --allow-untrusted \
    add --no-scripts --force-overwrite honk luci-app-honk

echo ">>> 正在向 rootfs 注入 Honk 独立子源与 ECDSA 验签公钥..."
mkdir -p "$TARGET_DIR/etc/apk/keys" "$TARGET_DIR/etc/apk/repositories.d"
cp -f "$TOPDIR/honk_apks/dllkids-feed.pub.pem" "$TARGET_DIR/etc/apk/keys/dllkids-feed.pub.pem"
echo "https://down.dllkids.xyz/openwrt-feed/honk/25.12/aarch64_cortex-a53/packages.adb" \
    > "$TARGET_DIR/etc/apk/repositories.d/honk.list"

chmod -R 755 "$TARGET_DIR/etc/init.d/honk" "$TARGET_DIR/usr/bin/honk"* \
    "$TARGET_DIR/usr/share/honk" "$TARGET_DIR/usr/libexec/rpcd" 2>/dev/null || true

if ! "$APK_BIN" --root "$TARGET_DIR" info -e honk >/dev/null 2>&1 || \
   ! "$APK_BIN" --root "$TARGET_DIR" info -e luci-app-honk >/dev/null 2>&1; then
    echo "❌ 错误：APK 包管理器未能识别 honk 或 luci-app-honk，终止构建！"
    exit 1
fi
echo "✅ APK 包管理器已正式识别: $("$APK_BIN" --root "$TARGET_DIR" list -I honk luci-app-honk)"
EOF
chmod +x honk_apks/install_honk.sh

if ! grep -q "install_honk.sh" package/Makefile; then
    sed -i '/\$(call prepare_rootfs,\$(TARGET_DIR),\$(TOPDIR)\/files)/i \\t\$(TOPDIR)/honk_apks/install_honk.sh "\$(TOPDIR)" "\$(TARGET_DIR)" "\$(STAGING_DIR_HOST)/bin/apk"' package/Makefile
fi

# 7. 确保 uci-defaults 具备可执行权限
chmod +x files/etc/uci-defaults/* 2>/dev/null || true

# 8. 自动同步上游 Honk Makefile 依赖 + 强制锁定已知底座依赖（防止上游新增依赖导致编完报错）
echo "=== 正在从上游 Makefile 自动提取 Honk / LuCI 运行时依赖 ==="
python3 - "${HONK_TAG:-main}" << 'PYEOF' >> .config
import re, sys, urllib.request

tag = sys.argv[1]
paths = ["honk/Makefile", "luci-app-honk/Makefile"]
skip = {"honk", "luci-app-honk", "vmlinux-btf", "libc", "libgcc", "librt", "libpthread"}
pkgs = set()

for path in paths:
    text = None
    for ref in (tag, "main"):
        url = f"https://raw.githubusercontent.com/kenzok8/openwrt-honk/{ref}/{path}"
        try:
            text = urllib.request.urlopen(url, timeout=20).read().decode("utf-8", "ignore")
            break
        except Exception as e:
            print(f"# [warn] 拉取 {url} 失败: {e}", file=sys.stderr)
    if not text:
        continue
    text = re.sub(r"\\\r?\n", " ", text)
    for line in text.splitlines():
        if re.match(r"^\s*(LUCI_)?DEPENDS\s*[:+?]?=", line):
            rhs = line.split("=", 1)[1]
            for token in rhs.split():
                if not token.startswith("+"):
                    continue
                token = token.lstrip("+")
                if ":" in token:
                    cond, dep = token.rsplit(":", 1)
                    if any(k in cond for k in ("!", "IPV6", "LINUX_6_6")):
                        continue
                    token = dep
                token = re.sub(r"[<>=@].*$", "", token).strip()
                if re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._+-]*", token) and token not in skip:
                    pkgs.add(token)

for p in sorted(pkgs):
    print(f"CONFIG_PACKAGE_{p}=y")
    print(f"  + auto-dep from upstream Makefile: {p}", file=sys.stderr)
PYEOF

cat >> .config << 'EOF'
CONFIG_KERNEL_NET_NS=y
CONFIG_KERNEL_FUNCTION_TRACER=y
CONFIG_KERNEL_DYNAMIC_FTRACE=y
CONFIG_PACKAGE_ca-bundle=y
CONFIG_PACKAGE_cgi-io=y
CONFIG_PACKAGE_ucode-mod-socket=y
CONFIG_PACKAGE_usign=y
CONFIG_PACKAGE_coreutils=y
CONFIG_PACKAGE_coreutils-stat=y
CONFIG_PACKAGE_sqlite3-cli=y
CONFIG_PACKAGE_ip-full=y
CONFIG_PACKAGE_kmod-sched-core=y
CONFIG_PACKAGE_kmod-sched-bpf=y
CONFIG_PACKAGE_kmod-veth=y
CONFIG_PACKAGE_kmod-nft-queue=y
EOF

make defconfig

PROTECT_LIST="luci-app-firewall|luci-app-package-manager|luci-app-aurora-config"
echo "=== 正在扫描并清理非白名单 LuCI 应用 ==="
REMOVED_PLUGINS=()
for pkg in $(grep "=y" .config | grep "^CONFIG_PACKAGE_luci-app-" | grep -v -E "$PROTECT_LIST" | cut -d'=' -f1); do
    REMOVED_PLUGINS+=("$pkg")
    sed -i "/^${pkg}=y$/d" .config
    echo "# ${pkg} is not set" >> .config
done

for extra_pkg in \
    "CONFIG_PACKAGE_dae" "CONFIG_PACKAGE_daed" "CONFIG_PACKAGE_luci-app-daede" \
    "CONFIG_PACKAGE_ruby" "CONFIG_PACKAGE_vmlinux-btf" \
    "CONFIG_PACKAGE_openclash-core" "CONFIG_PACKAGE_luci-app-openclash" \
    "CONFIG_PACKAGE_adguardhome" "CONFIG_PACKAGE_luci-app-adguardhome" \
    "CONFIG_PACKAGE_luci-theme-bootstrap"; do
    if grep -q "^${extra_pkg}=y$" .config; then
        REMOVED_PLUGINS+=("$extra_pkg")
        sed -i "/^${extra_pkg}=y$/d" .config
        echo "# ${extra_pkg} is not set" >> .config
    fi
done

if [ ${#REMOVED_PLUGINS[@]} -gt 0 ]; then
    echo "🚨 已剔除多余组件："
    printf '   - %s\n' "${REMOVED_PLUGINS[@]}"
else
    echo "✨ 配置保持纯净，未发现多余组件！"
fi

make defconfig

echo "=== 最终确认：保留的 LuCI 组件与 Honk 核心依赖 ==="
grep "=y" .config | grep -E "CONFIG_PACKAGE_(luci-(app|theme|compat|lua)|kmod-(sched-bpf|nft-queue|veth)|coreutils-stat|sqlite3-cli|ip-full|ucode-mod-socket|usign)"
