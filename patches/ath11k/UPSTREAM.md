# 本地 ath11k 补丁来源

`patches/ath11k/` 由工作流 “Prepare tree” 之后的 `Apply local ath11k patches`
步骤复制到 `openwrt/package/kernel/mac80211/patches/ath11k/`，与上游补丁一起在
mac80211 包编译时按文件名顺序以 `-p1` 应用。

当前只保留 1 个本地补丁（961，内存补丁）。

| 文件 | 来源 | PR 内编号 | 作用 |
| --- | --- | --- | --- |
| `961-wifi-ath11k-use-private-page-frag-caches-for-rxdma.patch` | openwrt/openwrt#24254 | 951 | 每个 RXDMA ring 私有 `page_frag_cache`，RXDMA 与 CE 不再共用 per-CPU 页片段缓存 |

## 引入记录

- PR: https://github.com/openwrt/openwrt/pull/24254 （state: open, merged: false）
- 引入时 PR head: `2ab272d5bdab22626bc67a08906e2ed9fabd44b7`
- 引入日期: 2026-11-18
- 基线: openwrt main `27663a017a`，backports 7.2（`PKG_SOURCE_VERSION:=7.2`）
- 编号调整: PR 里原编号 950/951 与上游已有文件同号；当时重命名为 960/961。
  **2026-12-29 移除了 960（IRQ 幂等），只保留 961**，文件名维持 `961-...` 不变
  （仍排在所有上游 ath11k 补丁之后）。
- 移除 960 的原因：960 只防“固件崩溃恢复超时失败后再次 reset”导致 IRQ
  disable depth 叠加的极端路径，与内存增长无关；原作者在 linux-wireless
  回复中承认未在真机复现该序列，且 OpenWrt 已有 954（`e56c9d4`）在 crash
  teardown 前统一关 HIF IRQ。后续干净重提版 openwrt/openwrt#27477（957）
  也只收内存补丁，不带 IRQ 补丁。
- 与上游 954 的关系: 954 已在 `ath11k_core_reconfigure_on_crash()` 里先
  `ath11k_hif_irq_disable()` + `ath11k_hif_ce_irq_disable()` 再拆数据路径，
  所以原 951 的 core.c hunk 已不需要，已删除；961 只保留 dp.h / dp_rx.c 的
  页片段缓存改动（共 7 个 hunk：dp.h 2 个、dp_rx.c 5 个）。

## 交叉验证

- PR 评论里 `mahir-m01`（2026-11-11，main `3b197b2007` / backports 7.2）给出的
  刷新方案与本地 961 一致：编号排在 956 之后（960/961，现只用 961），hunk 1 重刷为
  `<linux/gfp.h>` 在 `<linux/fips.h>` 前、`<net/sock.h>` 在 `<linux/skbuff.h>` 之后。
- `Gibbo97` 的独立结论补充了第二点：上游 `e56c9d429ba0`（即 OpenWrt 954）已把 shutdown 集中到
  `ath11k_core_reconfigure_on_crash()` 锁内，所以 allocator 补丁里额外的
  `ath11k_hif_irq_disable()` 应当删除——与本地删除 core.c hunk 的做法一致。

## 每日巡检要判定的四种情况

1. **已不需要**：PR `state=closed` 且 `merged=true`，或 openwrt main 的
   `package/kernel/mac80211/patches/ath11k/` 里出现同内容/等价内存补丁
   （例如 #27477 的 957 合入，或上游 page_pool 方案合入并同步到 backports）→
   提示删掉本地 `961-*.patch`。
2. **需要同步**：PR `head.sha` 与上面记录不同 → 重新抓 `.patch` 并 rebase
   （注意仍只保留内存部分，不带 core.c hunk，编号保持在 956 之后）。
3. **不兼容**：上游 `mac80211/Makefile` 的 `PKG_SOURCE_VERSION` 换版，
   或 `patches/ath11k/` 下改到 `dp_rx.c` 的 RXDMA refill 分配/释放路径、
   `dp.h` 的 `struct dp_rxdma_ring` → 961 可能打不上或语义冲突，
   需要重新 rebase 并跑一次构建验证。
4. **正常**：以上都不成立，记录一行“本地补丁 961 正常”即可。

## 回滚

删除 `patches/ath11k/961-*.patch` 即可；工作流的复制步骤对空目录无副作用，
不需要改动任何其他文件。
