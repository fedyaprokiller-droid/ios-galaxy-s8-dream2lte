/*
 * dreamgpu - small userland check tool for the dreamlte Mali-G71 driver.
 *
 * The kernel side is xnu/patches/0136-dreamlte-mali-gpu-userclient.patch:
 * SWEET GPU registers an IOService named ExynosMaliGPU and exposes
 * ExynosMaliGPUUserClient with these selectors:
 *
 *   0 read32   in[0]=offset           -> out[0]=value   (domain must be on)
 *   1 write32  in[0]=offset, in[1]=v                     (domain must be on)
 *   2 powerOn                           -> out[0]=status
 *   3 powerOff                          -> out[0]=status
 *   4 mapCmd                            -> out[0]=user VA, out[1]=length
 *   5 info                              -> out[0]=gpu_id, out[1]=cmd length,
 *                                          out[2..3]=page 0 phys lo/hi
 *   6 cmdPage  in[0]=page index         -> out[0..1]=phys lo/hi, out[2]=len
 *
 * This tool does not use any private framework: it links IOKit and talks to
 * the service directly.  It is meant to be run in NewTerm:
 *
 *   dreamgpu selftest          # info + status + map + cmdpage + job (no reset)
 *   dreamgpu info
 *   dreamgpu status
 *   dreamgpu reset --force     # GPU_CMD soft reset + RESET_COMPLETED poll
 *   dreamgpu map [--dump]      # selector 4, verifies the user mapping
 *   dreamgpu cmdpage 0
 *   dreamgpu read32 0x0 8
 *   dreamgpu write32 0x24 0x100 --force
 *   dreamgpu job               # builds a SET_VALUE descriptor, never submits
 *   dreamgpu job --submit --force   # reserved for a later MMU/shader stage
 *
 * Reading and writing registers requires the G3D power domain to be on.  The
 * kernel probe deliberately leaves it off, so every command powers it on and
 * drops it again afterwards unless --keep-on is given.
 *
 * The job command prepares a Bifrost SET_VALUE job in the shared command
 * buffer and prints every register write a submission would need.  It does
 * not submit by default: this kernel has no GPU interrupt handler and no MMU
 * page tables, so a real start could stall the GPU with no way to recover
 * except a reboot.  --submit --force exists only for the next bring-up stage.
 *
 * 2026-12-11: `selftest` used to include the soft reset, and on the device it
 * froze the whole phone (no display, no adb, only a forced power cycle).  A
 * soft reset of a G3D domain that no firmware/MMU init has touched can wedge
 * the AXI interconnect, and there is no bus timeout to recover.  The reset is
 * therefore no longer part of selftest and needs an explicit --force; the
 * quiescent commands (info/status/map/cmdpage/job prepare) stay as they were.
 */

#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <mach/mach.h>
#include <mach/mach_error.h>

/* ---- Mali-G71 (Bifrost gen1) registers, from panfrost_regs.h -------------- */

#define MALI_SIZE                   0x5000

#define GPU_ID                      0x000
#define GPU_L2_FEATURES             0x004
#define GPU_CORE_FEATURES           0x008
#define GPU_TILER_FEATURES          0x00c
#define GPU_MEM_FEATURES            0x010
#define GPU_MMU_FEATURES            0x014
#define GPU_AS_PRESENT              0x018
#define GPU_JS_PRESENT              0x01c
#define GPU_INT_RAWSTAT             0x020
#define GPU_INT_CLEAR               0x024
#define GPU_INT_MASK                0x028
#define GPU_INT_STAT                0x02c
#define GPU_CMD                     0x030
#define GPU_STATUS                  0x034
#define GPU_LATEST_FLUSH_ID         0x038
#define GPU_FAULT_STATUS            0x03c
#define GPU_FAULT_ADDRESS_LO        0x040
#define GPU_FAULT_ADDRESS_HI        0x044
#define GPU_AFBC_FEATURES           0x04c
#define GPU_THREAD_MAX_THREADS      0x0a0
#define GPU_THREAD_MAX_WORKGROUP    0x0a4
#define GPU_THREAD_MAX_BARRIER      0x0a8
#define GPU_THREAD_FEATURES         0x0ac
#define GPU_TEXTURE_FEATURES(n)     (0x0b0 + (n) * 4)
#define GPU_JS_FEATURES(n)          (0x0c0 + (n) * 4)
#define GPU_SHADER_PRESENT_LO       0x100
#define GPU_SHADER_PRESENT_HI       0x104
#define GPU_TILER_PRESENT_LO        0x110
#define GPU_TILER_PRESENT_HI        0x114
#define GPU_L2_PRESENT_LO           0x120
#define GPU_L2_PRESENT_HI           0x124
#define GPU_STACK_PRESENT_LO        0xe00
#define GPU_STACK_PRESENT_HI        0xe04
#define GPU_COHERENCY_FEATURES      0x300
#define GPU_JM_CONFIG               0xf00
#define GPU_SHADER_CONFIG           0xf04
#define GPU_TILER_CONFIG            0xf08
#define GPU_L2_MMU_CONFIG           0xf0c

#define GPU_IRQ_FAULT               0x00000001
#define GPU_IRQ_MULTIPLE_FAULT      0x00000080
#define GPU_IRQ_RESET_COMPLETED     0x00000100

#define GPU_CMD_SOFT_RESET          0x01
#define GPU_CMD_CLEAN_CACHES        0x07
#define GPU_CMD_CLEAN_INV_CACHES    0x08

#define JOB_INT_RAWSTAT             0x1000
#define JOB_INT_CLEAR               0x1004
#define JOB_INT_MASK                0x1008
#define JOB_INT_STAT                0x100c
#define JS_BASE                     0x1800
#define JS_SLOT_STRIDE              0x80
#define JS_HEAD_LO(n)               (JS_BASE + (n) * JS_SLOT_STRIDE + 0x00)
#define JS_HEAD_HI(n)               (JS_BASE + (n) * JS_SLOT_STRIDE + 0x04)
#define JS_TAIL_LO(n)               (JS_BASE + (n) * JS_SLOT_STRIDE + 0x08)
#define JS_TAIL_HI(n)               (JS_BASE + (n) * JS_SLOT_STRIDE + 0x0c)
#define JS_CONFIG(n)                (JS_BASE + (n) * JS_SLOT_STRIDE + 0x18)
#define JS_COMMAND(n)               (JS_BASE + (n) * JS_SLOT_STRIDE + 0x20)
#define JS_STATUS(n)                (JS_BASE + (n) * JS_SLOT_STRIDE + 0x24)
#define JS_COMMAND_START            0x01
#define JS_COMMAND_SOFT_STOP        0x02
#define JS_COMMAND_HARD_STOP        0x03

#define AS_BASE                     0x2400
#define MMU_AS_SHIFT                6
#define AS_COMMAND(as)              (AS_BASE + ((as) << MMU_AS_SHIFT) + 0x18)
#define AS_FAULTSTATUS(as)          (AS_BASE + ((as) << MMU_AS_SHIFT) + 0x1c)
#define AS_STATUS(as)               (AS_BASE + ((as) << MMU_AS_SHIFT) + 0x28)

/* ---- user client selectors (keep in sync with the kernel patch) ---------- */

enum {
	SEL_READ32   = 0,
	SEL_WRITE32  = 1,
	SEL_POWER_ON = 2,
	SEL_POWER_OFF = 3,
	SEL_MAP_CMD  = 4,
	SEL_INFO     = 5,
	SEL_CMD_PAGE = 6
};

/* ---- opener -------------------------------------------------------------- */

static io_service_t g_service;
static io_connect_t g_conn;
static int g_keep_on;
static int g_verbose;

static void
usage(const char *argv0)
{
	printf(
	    "dreamgpu - check the dreamlte ExynosMaliGPUUserClient\n"
	    "\n"
	    "  %s info                 GPU id, command buffer, page 0 address\n"
	    "  %s status               power on, dump features/status/JS/MMU, power off\n"
	    "  %s read32 <off> [n]     read n 32-bit registers (default 1)\n"
	    "  %s write32 <off> <val>  write one register (needs --force)\n"
	    "  %s power on|off         power the G3D domain explicitly\n"
	    "  %s map [--dump]         selector 4: map the 64 KiB command buffer\n"
	    "  %s cmdpage <n>|all      selector 6: physical address of a page\n"
	    "  %s reset --force        power on, soft reset, poll RESET_COMPLETED;\n"
	    "                          can freeze the whole phone\n"
	    "  %s job [--submit --force]\n"
	    "                          build a minimal SET_VALUE job descriptor;\n"
	    "                          submission is refused unless both flags are set\n"
	    "  %s selftest             info + status + map + cmdpage + job (no reset)\n"
	    "  %s props                IORegistry properties gpu-id / gpu-alive\n"
	    "\n"
	    "common options:\n"
	    "  --keep-on      leave pd-g3d powered at exit\n"
	    "  --verbose, -v  print each selector call and its return code\n"
	    "\n"
	    "Register offsets are in bytes, 4-byte aligned, < 0x%x.\n",
	    argv0, argv0, argv0, argv0, argv0, argv0, argv0, argv0, argv0, argv0,
	    argv0, MALI_SIZE);
}

static void
fail_open(void)
{
	fprintf(stderr,
	    "dreamgpu: no ExynosMaliGPU service.\n"
	    "  - is the kernel the 0136+ build with the user client?\n"
	    "  - did the boot use dreamgpu=1?\n"
	    "  - check `ioreg -l | grep -i mali` or the boot log line\n"
	    "    \"SWEET GPU: probe complete (user client ready)\".\n");
	exit(1);
}

static int
open_gpu(void)
{
	io_iterator_t iter = IO_OBJECT_NULL;
	io_service_t svc = IO_OBJECT_NULL;

	g_service = IOServiceGetMatchingService(kIOMainPortDefault,
	    IOServiceMatching("ExynosMaliGPU"));
	if (!g_service) {
		g_service = IOServiceGetMatchingService(kIOMainPortDefault,
		    IOServiceNameMatching("ExynosMaliGPU"));
	}
	if (!g_service) {
		/* Last resort: walk IOService instances and match the class. */
		if (IOServiceGetMatchingServices(kIOMainPortDefault,
		    IOServiceMatching("IOService"), &iter) == KERN_SUCCESS) {
			while ((svc = IOIteratorNext(iter)) != IO_OBJECT_NULL) {
				if (IOObjectConformsTo(svc, "ExynosMaliGPU")) {
					g_service = svc;
					break;
				}
				IOObjectRelease(svc);
			}
			IOObjectRelease(iter);
		}
	}
	if (!g_service) {
		return 0;
	}

	kern_return_t kr = IOServiceOpen(g_service, mach_task_self(), 0, &g_conn);
	if (kr != KERN_SUCCESS) {
		fprintf(stderr, "dreamgpu: IOServiceOpen failed: 0x%x (%s)\n",
		    kr, mach_error_string(kr));
		return 0;
	}
	if (g_verbose) {
		io_name_t name;
		if (IOObjectGetClass(g_service, name) == KERN_SUCCESS) {
			printf("dreamgpu: service %s opened\n", name);
		}
	}
	return 1;
}

static kern_return_t
call(io_connect_t conn, uint32_t sel, const uint64_t *in, uint32_t inCount,
    uint64_t *out, uint32_t *outCount)
{
	kern_return_t kr = IOConnectCallScalarMethod(conn, sel, in, inCount,
	    out, outCount);
	if (g_verbose) {
		printf("  sel %u in %u out %u -> 0x%x (%s)\n",
		    sel, inCount, outCount ? *outCount : 0, kr,
		    mach_error_string(kr));
	}
	return kr;
}

static uint64_t
power_on(void)
{
	uint64_t out = 0;
	uint32_t n = 1;
	kern_return_t kr = call(g_conn, SEL_POWER_ON, NULL, 0, &out, &n);
	if (kr != KERN_SUCCESS) {
		fprintf(stderr, "dreamgpu: powerOn failed: 0x%x (%s)\n",
		    kr, mach_error_string(kr));
		return 0xffffffffu;
	}
	return out;
}

static uint64_t
power_off(void)
{
	uint64_t out = 0;
	uint32_t n = 1;
	kern_return_t kr = call(g_conn, SEL_POWER_OFF, NULL, 0, &out, &n);
	if (kr != KERN_SUCCESS) {
		fprintf(stderr, "dreamgpu: powerOff failed: 0x%x (%s)\n",
		    kr, mach_error_string(kr));
		return 0xffffffffu;
	}
	return out;
}

/* ---- register helpers ---------------------------------------------------- */

struct regname {
	uint32_t off;
	const char *name;
};

static const struct regname gpu_regnames[] = {
	{ GPU_ID, "GPU_ID" },
	{ GPU_L2_FEATURES, "L2_FEATURES" },
	{ GPU_CORE_FEATURES, "CORE_FEATURES" },
	{ GPU_TILER_FEATURES, "TILER_FEATURES" },
	{ GPU_MEM_FEATURES, "MEM_FEATURES" },
	{ GPU_MMU_FEATURES, "MMU_FEATURES" },
	{ GPU_AS_PRESENT, "AS_PRESENT" },
	{ GPU_JS_PRESENT, "JS_PRESENT" },
	{ GPU_INT_RAWSTAT, "INT_RAWSTAT" },
	{ GPU_INT_CLEAR, "INT_CLEAR" },
	{ GPU_INT_MASK, "INT_MASK" },
	{ GPU_INT_STAT, "INT_STAT" },
	{ GPU_CMD, "GPU_CMD" },
	{ GPU_STATUS, "GPU_STATUS" },
	{ GPU_LATEST_FLUSH_ID, "LATEST_FLUSH_ID" },
	{ GPU_FAULT_STATUS, "FAULT_STATUS" },
	{ GPU_FAULT_ADDRESS_LO, "FAULT_ADDRESS_LO" },
	{ GPU_FAULT_ADDRESS_HI, "FAULT_ADDRESS_HI" },
	{ GPU_AFBC_FEATURES, "AFBC_FEATURES" },
	{ GPU_THREAD_MAX_THREADS, "THREAD_MAX_THREADS" },
	{ GPU_THREAD_MAX_WORKGROUP, "THREAD_MAX_WORKGROUP" },
	{ GPU_THREAD_MAX_BARRIER, "THREAD_MAX_BARRIER" },
	{ GPU_THREAD_FEATURES, "THREAD_FEATURES" },
	{ GPU_SHADER_PRESENT_LO, "SHADER_PRESENT_LO" },
	{ GPU_SHADER_PRESENT_HI, "SHADER_PRESENT_HI" },
	{ GPU_TILER_PRESENT_LO, "TILER_PRESENT_LO" },
	{ GPU_TILER_PRESENT_HI, "TILER_PRESENT_HI" },
	{ GPU_L2_PRESENT_LO, "L2_PRESENT_LO" },
	{ GPU_L2_PRESENT_HI, "L2_PRESENT_HI" },
	{ GPU_COHERENCY_FEATURES, "COHERENCY_FEATURES" },
	{ GPU_JM_CONFIG, "JM_CONFIG" },
	{ GPU_SHADER_CONFIG, "SHADER_CONFIG" },
	{ GPU_TILER_CONFIG, "TILER_CONFIG" },
	{ GPU_L2_MMU_CONFIG, "L2_MMU_CONFIG" },
	{ JOB_INT_RAWSTAT, "JOB_INT_RAWSTAT" },
	{ JOB_INT_MASK, "JOB_INT_MASK" },
	{ JOB_INT_STAT, "JOB_INT_STAT" },
};

static const char *
regname(uint32_t off)
{
	for (size_t i = 0; i < sizeof(gpu_regnames) / sizeof(gpu_regnames[0]); i++) {
		if (gpu_regnames[i].off == off) {
			return gpu_regnames[i].name;
		}
	}
	for (unsigned slot = 0; slot < 8; slot++) {
		static char b[8][32];
		if (off == JS_HEAD_LO(slot)) {
			snprintf(b[slot], sizeof(b[slot]), "JS_HEAD_LO(%u)", slot);
			return b[slot];
		}
		if (off == JS_HEAD_HI(slot)) {
			snprintf(b[slot], sizeof(b[slot]), "JS_HEAD_HI(%u)", slot);
			return b[slot];
		}
		if (off == JS_TAIL_LO(slot)) {
			snprintf(b[slot], sizeof(b[slot]), "JS_TAIL_LO(%u)", slot);
			return b[slot];
		}
		if (off == JS_TAIL_HI(slot)) {
			snprintf(b[slot], sizeof(b[slot]), "JS_TAIL_HI(%u)", slot);
			return b[slot];
		}
		if (off == JS_CONFIG(slot)) {
			snprintf(b[slot], sizeof(b[slot]), "JS_CONFIG(%u)", slot);
			return b[slot];
		}
		if (off == JS_COMMAND(slot)) {
			snprintf(b[slot], sizeof(b[slot]), "JS_COMMAND(%u)", slot);
			return b[slot];
		}
		if (off == JS_STATUS(slot)) {
			snprintf(b[slot], sizeof(b[slot]), "JS_STATUS(%u)", slot);
			return b[slot];
		}
	}
	return "reg";
}

static int
rd32(uint32_t off, uint32_t *val)
{
	uint64_t in = off, out = 0;
	uint32_t n = 1;
	kern_return_t kr = call(g_conn, SEL_READ32, &in, 1, &out, &n);
	if (kr != KERN_SUCCESS) {
		fprintf(stderr, "dreamgpu: read32 0x%x failed: 0x%x (%s)\n",
		    off, kr, mach_error_string(kr));
		return 0;
	}
	*val = (uint32_t)out;
	return 1;
}

static int
wr32(uint32_t off, uint32_t val)
{
	uint64_t in[2] = { off, val };
	kern_return_t kr = call(g_conn, SEL_WRITE32, in, 2, NULL, NULL);
	if (kr != KERN_SUCCESS) {
		fprintf(stderr, "dreamgpu: write32 0x%x <- 0x%08x failed: 0x%x (%s)\n",
		    off, val, kr, mach_error_string(kr));
		return 0;
	}
	return 1;
}

/* ---- decoding ------------------------------------------------------------ */

static const char *
mali_model(uint32_t id)
{
	switch (id & 0xf00f0000u) {
	case 0x60000000u:
		return "Mali-G71 (Bifrost gen1)";
	case 0x60100000u:
		return "Mali-G72";
	case 0x70000000u:
		return "Mali-G76";
	default:
		return "unknown Mali";
	}
}

static void
print_feature_summary(const char *tag, uint32_t id, uint32_t l2, uint32_t core,
    uint32_t tiler, uint32_t mem, uint32_t mmu, uint32_t as, uint32_t js)
{
	printf("%sGPU_ID 0x%08x = %s (arch %u.%u rev %u product %u)\n", tag,
	    id, mali_model(id), (id >> 28) & 0xf, (id >> 24) & 0xf,
	    (id >> 20) & 0xf, (id >> 16) & 0xf);
	printf("%sL2 0x%08x core 0x%08x tiler 0x%08x mem 0x%08x\n",
	    tag, l2, core, tiler, mem);
	printf("%sMMU VA %u bits PA %u bits, AS_PRESENT 0x%02x, JS_PRESENT 0x%02x (%u slots)\n",
	    tag, mmu & 0xff, (mmu >> 8) & 0xff, as, js,
	    (unsigned)__builtin_popcount(js));
}

/* ---- commands ------------------------------------------------------------ */

static int
cmd_info(void)
{
	uint64_t out[4] = { 0, 0, 0, 0 };
	uint32_t n = 4;
	kern_return_t kr = call(g_conn, SEL_INFO, NULL, 0, out, &n);

	if (kr != KERN_SUCCESS) {
		fprintf(stderr, "dreamgpu: info failed: 0x%x (%s)\n",
		    kr, mach_error_string(kr));
		return 1;
	}
	uint32_t id = (uint32_t)out[0];
	uint64_t size = out[1];
	uint64_t pa = out[2] | (out[3] << 32);

	printf("gpu-id      0x%08x = %s\n", id, mali_model(id));
	printf("cmd buffer  %llu bytes (%llu KiB)\n",
	    (unsigned long long)size, (unsigned long long)(size / 1024));
	printf("page 0 PA   0x%llx\n", (unsigned long long)pa);
	if (pa & 0xfff) {
		printf("             (warning: not 4 KiB aligned)\n");
	}
	return 0;
}

static int
cmd_props(void)
{
	CFTypeRef v;

	v = IORegistryEntryCreateCFProperty(g_service, CFSTR("gpu-id"),
	    kCFAllocatorDefault, 0);
	if (v) {
		long long id = 0;
		CFNumberGetValue((CFNumberRef)v, kCFNumberLongLongType, &id);
		printf("IORegistry gpu-id   0x%llx\n", id);
		CFRelease(v);
	} else {
		printf("IORegistry gpu-id   (absent)\n");
	}
	v = IORegistryEntryCreateCFProperty(g_service, CFSTR("gpu-alive"),
	    kCFAllocatorDefault, 0);
	if (v) {
		printf("IORegistry gpu-alive %s\n",
		    CFBooleanGetValue((CFBooleanRef)v) ? "true" : "false");
		CFRelease(v);
	} else {
		printf("IORegistry gpu-alive (absent)\n");
	}
	return 0;
}

static int
cmd_status(void)
{
	uint64_t st = power_on();
	if (st == 0xffffffffu) {
		return 1;
	}
	printf("powerOn -> pmu status 0x%llx\n", (unsigned long long)st);
	if (st != 0xf) {
		printf("  warning: G3D domain did not report 0xf\n");
	}

	uint32_t id = 0, l2 = 0, core = 0, tiler = 0, mem = 0, mmu = 0;
	uint32_t as = 0, js = 0;
	rd32(GPU_ID, &id);
	rd32(GPU_L2_FEATURES, &l2);
	rd32(GPU_CORE_FEATURES, &core);
	rd32(GPU_TILER_FEATURES, &tiler);
	rd32(GPU_MEM_FEATURES, &mem);
	rd32(GPU_MMU_FEATURES, &mmu);
	rd32(GPU_AS_PRESENT, &as);
	rd32(GPU_JS_PRESENT, &js);
	print_feature_summary("", id, l2, core, tiler, mem, mmu, as, js);

	uint32_t status = 0, raw = 0, mask = 0, istat = 0, fault = 0;
	uint32_t flo = 0, fhi = 0, shlo = 0, shhi = 0, tilo = 0, tihi = 0;
	uint32_t l2lo = 0, l2hi = 0, afbc = 0, threads = 0, wg = 0, bar = 0;
	uint32_t coh = 0, jmcfg = 0, shcfg = 0, tlcfg = 0, mmucfg = 0;

	if (rd32(GPU_STATUS, &status) && rd32(GPU_INT_RAWSTAT, &raw) &&
	    rd32(GPU_INT_MASK, &mask) && rd32(GPU_INT_STAT, &istat) &&
	    rd32(GPU_FAULT_STATUS, &fault) &&
	    rd32(GPU_FAULT_ADDRESS_LO, &flo) && rd32(GPU_FAULT_ADDRESS_HI, &fhi) &&
	    rd32(GPU_SHADER_PRESENT_LO, &shlo) && rd32(GPU_SHADER_PRESENT_HI, &shhi) &&
	    rd32(GPU_TILER_PRESENT_LO, &tilo) && rd32(GPU_TILER_PRESENT_HI, &tihi) &&
	    rd32(GPU_L2_PRESENT_LO, &l2lo) && rd32(GPU_L2_PRESENT_HI, &l2hi) &&
	    rd32(GPU_AFBC_FEATURES, &afbc) &&
	    rd32(GPU_THREAD_MAX_THREADS, &threads) &&
	    rd32(GPU_THREAD_MAX_WORKGROUP, &wg) &&
	    rd32(GPU_THREAD_MAX_BARRIER, &bar) &&
	    rd32(GPU_COHERENCY_FEATURES, &coh) &&
	    rd32(GPU_JM_CONFIG, &jmcfg) && rd32(GPU_SHADER_CONFIG, &shcfg) &&
	    rd32(GPU_TILER_CONFIG, &tlcfg) && rd32(GPU_L2_MMU_CONFIG, &mmucfg)) {
		printf("status 0x%08x rawstat 0x%08x mask 0x%08x stat 0x%08x\n",
		    status, raw, mask, istat);
		printf("fault  0x%08x addr 0x%08x%08x\n", fault, fhi, flo);
		printf("shader present 0x%08x%08x tiler 0x%08x%08x l2 0x%08x%08x\n",
		    shhi, shlo, tihi, tilo, l2hi, l2lo);
		printf("afbc 0x%08x threads %u wg %u barrier %u coherency 0x%08x\n",
		    afbc, threads, wg, bar, coh);
		printf("JM 0x%08x shader 0x%08x tiler 0x%08x L2/MMU 0x%08x\n",
		    jmcfg, shcfg, tlcfg, mmucfg);
	} else {
		printf("(some register reads failed)\n");
	}

	for (unsigned slot = 0; slot < 8; slot++) {
		if (!(js & (1u << slot))) {
			continue;
		}
		uint32_t head = 0, tail = 0, cfg = 0, cmd = 0, jst = 0, feat = 0;
		uint32_t hhi = 0, thi = 0;
		rd32(JS_HEAD_LO(slot), &head);
		rd32(JS_HEAD_HI(slot), &hhi);
		rd32(JS_TAIL_LO(slot), &tail);
		rd32(JS_TAIL_HI(slot), &thi);
		rd32(JS_CONFIG(slot), &cfg);
		rd32(JS_COMMAND(slot), &cmd);
		rd32(JS_STATUS(slot), &jst);
		rd32(GPU_JS_FEATURES(slot), &feat);
		printf("js%u: head 0x%08x%08x tail 0x%08x%08x cfg 0x%08x cmd 0x%08x status 0x%08x feat 0x%08x\n",
		    slot, hhi, head, thi, tail, cfg, cmd, jst, feat);
	}
	for (unsigned a = 0; a < 8; a++) {
		if (!(as & (1u << a))) {
			continue;
		}
		uint32_t ast = 0, afs = 0;
		rd32(AS_STATUS(a), &ast);
		rd32(AS_FAULTSTATUS(a), &afs);
		printf("as%u: status 0x%08x faultstatus 0x%08x\n", a, ast, afs);
	}

	if (!g_keep_on) {
		uint64_t offst = power_off();
		printf("powerOff -> pmu status 0x%llx\n", (unsigned long long)offst);
	}
	return 0;
}

static int
cmd_read32(uint32_t off, unsigned count)
{
	uint64_t st = power_on();
	if (st == 0xffffffffu) {
		return 1;
	}
	for (unsigned i = 0; i < count; i++) {
		uint32_t o = off + i * 4;
		uint32_t v = 0;
		if (!rd32(o, &v)) {
			break;
		}
		printf("0x%04x %-20s 0x%08x\n", o, regname(o), v);
	}
	if (!g_keep_on) {
		power_off();
	}
	return 0;
}

static int
cmd_write32(uint32_t off, uint32_t val, int force)
{
	if (!force) {
		fprintf(stderr,
		    "dreamgpu: write32 changes hardware state; pass --force.\n"
		    "  Safe examples: 0x24 INT_CLEAR, 0x28 INT_MASK, 0x30 GPU_CMD.\n");
		return 1;
	}
	if (off >= MALI_SIZE || (off & 3)) {
		fprintf(stderr, "dreamgpu: offset 0x%x is out of range or unaligned\n", off);
		return 1;
	}
	uint64_t st = power_on();
	if (st == 0xffffffffu) {
		return 1;
	}
	if (!wr32(off, val)) {
		if (!g_keep_on) {
			power_off();
		}
		return 1;
	}
	uint32_t back = 0;
	if (rd32(off, &back)) {
		printf("0x%04x %-20s <- 0x%08x (readback 0x%08x)\n",
		    off, regname(off), val, back);
	}
	/* A write to GPU_INT_CLEAR is write-1-to-clear and reads back 0. */
	if (!g_keep_on) {
		power_off();
	}
	return 0;
}

static int
cmd_power(const char *arg)
{
	if (strcmp(arg, "on") == 0) {
		uint64_t st = power_on();
		printf("powerOn -> pmu status 0x%llx\n", (unsigned long long)st);
		if (st != 0xffffffffu) {
			g_keep_on = 1;
		}
		return st == 0xffffffffu;
	}
	if (strcmp(arg, "off") == 0) {
		uint64_t st = power_off();
		printf("powerOff -> pmu status 0x%llx\n", (unsigned long long)st);
		if (st != 0xffffffffu && st != 0) {
			printf("  warning: domain did not report off\n");
		}
		g_keep_on = 1;  /* do not power off again at exit */
		return st == 0xffffffffu;
	}
	fprintf(stderr, "dreamgpu: power needs on|off\n");
	return 1;
}

/* selector 4: createMappingInTask() returns an address in this task. */
static void *
map_cmd(uint64_t *len_out)
{
	uint64_t out[2] = { 0, 0 };
	uint32_t n = 2;
	kern_return_t kr = call(g_conn, SEL_MAP_CMD, NULL, 0, out, &n);
	if (kr != KERN_SUCCESS) {
		fprintf(stderr, "dreamgpu: mapCmd failed: 0x%x (%s)\n",
		    kr, mach_error_string(kr));
		return NULL;
	}
	if (len_out) {
		*len_out = out[1];
	}
	return (void *)(uintptr_t)out[0];
}

static int
cmd_map(int dump)
{
	uint64_t len = 0;
	void *p = map_cmd(&len);
	if (!p) {
		return 1;
	}
	printf("cmd map VA %p length %llu\n", p, (unsigned long long)len);
	if (len < 0x1000) {
		fprintf(stderr, "dreamgpu: mapping is too small\n");
		return 1;
	}

	/* Verify that the mapping is really ours: write, read back, restore. */
	volatile uint32_t *slot = (volatile uint32_t *)((uint8_t *)p + 0x800);
	uint32_t old = *slot;
	uint32_t magic = 0xd6e8a17bu;
	*slot = magic;
	__asm__ volatile("dmb sy" ::: "memory");
	uint32_t got = *slot;
	*slot = old;
	printf("map check 0x800: wrote 0x%08x read 0x%08x -> %s\n",
	    magic, got, got == magic ? "PASS" : "FAIL");

	if (dump) {
		const uint8_t *b = (const uint8_t *)p;
		for (unsigned y = 0; y < 4; y++) {
			printf("  %04x:", y * 16);
			for (unsigned x = 0; x < 16; x++) {
				printf(" %02x", b[y * 16 + x]);
			}
			printf("\n");
		}
	}
	return got == magic ? 0 : 1;
}

static int
page_phys(unsigned page, uint64_t *pa, uint64_t *len)
{
	uint64_t out[3] = { 0, 0, 0 };
	uint32_t n = 3;
	uint64_t in = page;
	kern_return_t kr = call(g_conn, SEL_CMD_PAGE, &in, 1, out, &n);
	if (kr != KERN_SUCCESS) {
		return 0;
	}
	*pa = out[0] | (out[1] << 32);
	*len = out[2];
	return 1;
}

static int
cmd_cmdpage(unsigned page)
{
	uint64_t pa = 0, len = 0;
	if (!page_phys(page, &pa, &len)) {
		fprintf(stderr, "dreamgpu: cmdPage %u: no such page\n", page);
		return 1;
	}
	printf("page %-2u PA 0x%08llx length %llu\n", page,
	    (unsigned long long)pa, (unsigned long long)len);
	return 0;
}

static int
cmd_cmdpage_all(void)
{
	unsigned shown = 0;

	for (unsigned page = 0; page < 16; page++) {
		uint64_t pa = 0, len = 0;
		if (!page_phys(page, &pa, &len)) {
			break;
		}
		printf("page %-2u PA 0x%08llx length %llu\n", page,
		    (unsigned long long)pa, (unsigned long long)len);
		shown++;
	}
	if (shown == 0) {
		fprintf(stderr, "dreamgpu: the kernel returned no pages\n");
		return 1;
	}
	printf("%u page%s, %llu KiB total\n", shown, shown == 1 ? "" : "s",
	    (unsigned long long)shown * 4);
	return 0;
}


static int
cmd_reset(int force)
{
	if (!force) {
		fprintf(stderr,
		    "dreamgpu: a soft reset of the uninitialised G3D domain can wedge the\n"
		    "AXI interconnect and freeze the whole phone (seen 2026-12-11).\n"
		    "Pass --force only if you are ready to power-cycle the phone.\n");
		return 1;
	}
	uint64_t st = power_on();
	if (st == 0xffffffffu) {
		return 1;
	}
	printf("powerOn -> pmu status 0x%llx\n", (unsigned long long)st);

	uint32_t status = 0, raw = 0, fault = 0;
	rd32(GPU_STATUS, &status);
	rd32(GPU_INT_RAWSTAT, &raw);
	printf("before: status 0x%08x int_rawstat 0x%08x\n", status, raw);

	/* Clear stale completion bits, then ask for a soft reset. */
	wr32(GPU_INT_CLEAR, GPU_IRQ_RESET_COMPLETED);
	int ok = 0;
	if (wr32(GPU_CMD, GPU_CMD_SOFT_RESET)) {
		for (int i = 0; i < 100; i++) {
			raw = 0;
			if (rd32(GPU_INT_RAWSTAT, &raw) &&
			    (raw & GPU_IRQ_RESET_COMPLETED)) {
				ok = 1;
				break;
			}
			usleep(1000);
		}
	}
	rd32(GPU_STATUS, &status);
	rd32(GPU_FAULT_STATUS, &fault);
	printf("after:  status 0x%08x int_rawstat 0x%08x fault 0x%08x\n",
	    status, raw, fault);
	printf("soft reset: %s\n", ok ? "PASS (RESET_COMPLETED)" :
	    "did not report completion");
	if (ok) {
		wr32(GPU_INT_CLEAR, GPU_IRQ_RESET_COMPLETED);
	}

	if (!g_keep_on) {
		uint64_t offst = power_off();
		printf("powerOff -> pmu status 0x%llx\n", (unsigned long long)offst);
	}
	return ok ? 0 : 1;
}

/*
 * Prepare a Bifrost SET_VALUE job.  Everything stays inside page 0 of the
 * shared command buffer, so the job descriptor and its target are physically
 * contiguous.  This is deliberately not submitted by default.
 *
 * mali_job_descriptor_header (32 bytes), job_descriptor_size = 1 (64-bit job),
 * job_type = 2 (SET_VALUE).  Bifrost payloads start at +0x20; the payload is
 * struct mali_payload_set_value { u64 out; u64 value; } - the address to
 * write and the 64-bit value written there.
 */
#define JOB_OFFSET      0x100
#define JOB_TARGET_OFF  0x800
#define JOB_MAGIC       0xd6e8a17bu

static void
put32(uint8_t *p, size_t off, uint32_t v)
{
	memcpy(p + off, &v, 4);
}

static void
put64(uint8_t *p, size_t off, uint64_t v)
{
	memcpy(p + off, &v, 8);
}

static int
cmd_job(int submit, int force)
{
	uint64_t st = power_on();
	if (st == 0xffffffffu) {
		return 1;
	}
	uint32_t status = 0;
	rd32(GPU_STATUS, &status);
	printf("powerOn -> pmu status 0x%llx, GPU_STATUS 0x%08x\n",
	    (unsigned long long)st, status);

	uint64_t len = 0;
	uint8_t *p = map_cmd(&len);
	if (!p || len < 0x1000) {
		fprintf(stderr, "dreamgpu: command buffer unavailable\n");
		if (!g_keep_on) {
			power_off();
		}
		return 1;
	}

	/* Physical address of the descriptor: page 0 base + JOB_OFFSET.
	 * The kernel returns page size segments; page 0 is 4 KiB and our
	 * descriptor ends at +0x140, so it cannot cross into page 1. */
	uint64_t page_pa = 0, seg_len = 0;
	if (!page_phys(0, &page_pa, &seg_len)) {
		fprintf(stderr, "dreamgpu: cmdPage 0 failed\n");
		if (!g_keep_on) {
			power_off();
		}
		return 1;
	}
	if (seg_len < JOB_OFFSET + 0x40 || (page_pa & 0xfffu)) {
		fprintf(stderr, "dreamgpu: page 0 segment is not usable\n");
		if (!g_keep_on) {
			power_off();
		}
		return 1;
	}
	uint64_t desc_pa = page_pa + JOB_OFFSET;
	uint64_t target_pa = page_pa + JOB_TARGET_OFF;

	memset(p + JOB_OFFSET, 0, 0x40);
	/* exception_status, first_incomplete_task, fault_pointer = 0 */
	p[JOB_OFFSET + 0x10] = 0x01 | (0x02 << 1);  /* 64-bit job, SET_VALUE */
	p[JOB_OFFSET + 0x11] = 0x00;                /* no barrier, flags 0 */
	/* job_index 0, dependency indices 0, next_job 0 (end of chain) */
	put64(p, JOB_OFFSET + 0x18, 0);
	/* mali_payload_set_value: out, value */
	put64(p, JOB_OFFSET + 0x20, target_pa);
	put64(p, JOB_OFFSET + 0x28, JOB_MAGIC);
	put32(p, JOB_TARGET_OFF, 0);
	__asm__ volatile("dmb sy" ::: "memory");

	printf("descriptor PA 0x%llx (page 0 PA 0x%llx, segment %llu)\n",
	    (unsigned long long)desc_pa, (unsigned long long)page_pa,
	    (unsigned long long)seg_len);
	printf("target     PA 0x%llx <- 0x%08x\n",
	    (unsigned long long)target_pa, JOB_MAGIC);
	printf("descriptor bytes:\n");
	for (unsigned y = 0; y < 4; y++) {
		printf("  %04x:", JOB_OFFSET + y * 16);
		for (unsigned x = 0; x < 16; x++) {
			printf(" %02x", p[JOB_OFFSET + y * 16 + x]);
		}
		printf("\n");
	}

	uint32_t jsp = 0, jst = 0, jsst = 0;
	rd32(GPU_JS_PRESENT, &jsp);
	rd32(JS_STATUS(0), &jst);
	rd32(JS_CONFIG(0), &jsst);
	printf("JS_PRESENT 0x%02x, JS_STATUS(0) 0x%08x, JS_CONFIG(0) 0x%08x\n",
	    jsp, jst, jsst);

	printf("prepared, NOT submitted. A submission would write:\n");
	printf("  JS_CONFIG(0)  [0x1818] <- 0x00000000  (no MMU, no flush)\n");
	printf("  JS_HEAD_LO(0) [0x1800] <- 0x%08x\n", (uint32_t)desc_pa);
	printf("  JS_HEAD_HI(0) [0x1804] <- 0x%08x\n", (uint32_t)(desc_pa >> 32));
	printf("  JS_TAIL_LO(0) [0x1808] <- 0x%08x\n", (uint32_t)desc_pa);
	printf("  JS_TAIL_HI(0) [0x180c] <- 0x%08x\n", (uint32_t)(desc_pa >> 32));
	printf("  JS_COMMAND(0) [0x1820] <- 0x%08x  (START)\n", JS_COMMAND_START);
	printf("Not submitted because this kernel has no GPU IRQ handler and no\n"
	    "MMU page tables; a fault would only be recoverable by rebooting.\n");

	if (submit) {
		if (!force) {
			fprintf(stderr,
			    "dreamgpu: --submit also needs --force; refusing.\n");
		} else {
			fprintf(stderr, "dreamgpu: submitting SET_VALUE job...\n");
			/*
			 * The command buffer is cacheable user memory.  Without
			 * a data-cache clean the GPU may not see these bytes;
			 * a real submission stage must add cache maintenance
			 * (kernel side) before enabling this path.
			 */
			wr32(JS_HEAD_LO(0), (uint32_t)desc_pa);
			wr32(JS_HEAD_HI(0), (uint32_t)(desc_pa >> 32));
			wr32(JS_TAIL_LO(0), (uint32_t)desc_pa);
			wr32(JS_TAIL_HI(0), (uint32_t)(desc_pa >> 32));
			wr32(JS_COMMAND(0), JS_COMMAND_START);
			for (int i = 0; i < 200; i++) {
				uint32_t st2 = 0, js2 = 0;
				rd32(GPU_STATUS, &st2);
				rd32(JS_STATUS(0), &js2);
				if (js2 != jst) {
					printf("JS_STATUS(0) changed: 0x%08x -> 0x%08x\n",
					    jst, js2);
					break;
				}
				usleep(1000);
			}
			uint32_t tgt = 0;
			memcpy(&tgt, p + JOB_TARGET_OFF, 4);
			printf("target after submit: 0x%08x (%s)\n", tgt,
			    tgt == JOB_MAGIC ? "GPU WROTE IT" : "unchanged");
		}
	}

	if (!g_keep_on) {
		uint64_t offst = power_off();
		printf("powerOff -> pmu status 0x%llx\n", (unsigned long long)offst);
	}
	return 0;
}

static int
cmd_selftest(void)
{
	int fails = 0;
	printf("== info ==\n");
	fails += cmd_info() != 0;
	printf("\n== props ==\n");
	fails += cmd_props() != 0;
	printf("\n== status ==\n");
	fails += cmd_status() != 0;
	printf("\n== map ==\n");
	fails += cmd_map(1) != 0;
	printf("\n== cmdpage 0/1 ==\n");
	fails += cmd_cmdpage(0) != 0;
	fails += cmd_cmdpage(1) != 0;
	printf("\n== job prepare ==\n");
	fails += cmd_job(0, 0) != 0;
	printf("\nselftest: %s (%d failed step%s)\n",
	    fails ? "FAIL" : "PASS", fails, fails == 1 ? "" : "s");
	return fails ? 1 : 0;
}

static int
parse_u32(const char *s, uint32_t *out)
{
	char *end = NULL;
	errno = 0;
	unsigned long v = strtoul(s, &end, 0);
	if (errno || end == s || *end || v > 0xffffffffu) {
		return 0;
	}
	*out = (uint32_t)v;
	return 1;
}

int
main(int argc, char **argv)
{
	const char *cmd = NULL;
	const char *arg1 = NULL;
	const char *arg2 = NULL;
	int submit = 0, force = 0, dump = 0;

	for (int i = 1; i < argc; i++) {
		if (strcmp(argv[i], "--keep-on") == 0) {
			g_keep_on = 1;
		} else if (strcmp(argv[i], "--verbose") == 0 ||
		    strcmp(argv[i], "-v") == 0) {
			g_verbose = 1;
		} else if (strcmp(argv[i], "--force") == 0) {
			force = 1;
		} else if (strcmp(argv[i], "--submit") == 0) {
			submit = 1;
		} else if (strcmp(argv[i], "--dump") == 0) {
			dump = 1;
		} else if (!cmd) {
			cmd = argv[i];
		} else if (!arg1) {
			arg1 = argv[i];
		} else if (!arg2) {
			arg2 = argv[i];
		} else {
			fprintf(stderr, "dreamgpu: too many arguments\n");
			return 2;
		}
	}
	if (!cmd || strcmp(cmd, "help") == 0 || strcmp(cmd, "--help") == 0 ||
	    strcmp(cmd, "-h") == 0) {
		usage(argv[0]);
		return cmd ? 0 : 2;
	}

	if (!open_gpu()) {
		fail_open();
	}

	int rc = 0;
	if (strcmp(cmd, "info") == 0) {
		rc = cmd_info();
	} else if (strcmp(cmd, "props") == 0) {
		rc = cmd_props();
	} else if (strcmp(cmd, "status") == 0) {
		rc = cmd_status();
	} else if (strcmp(cmd, "reset") == 0) {
		rc = cmd_reset(force);
	} else if (strcmp(cmd, "map") == 0) {
		rc = cmd_map(dump);
	} else if (strcmp(cmd, "cmdpage") == 0) {
		if (arg1 && strcmp(arg1, "all") == 0) {
			rc = cmd_cmdpage_all();
		} else {
			uint32_t page = 0;
			if (!arg1 || !parse_u32(arg1, &page)) {
				fprintf(stderr, "dreamgpu: cmdpage needs a number\n");
				rc = 2;
			} else {
				rc = cmd_cmdpage(page);
			}
		}
	} else if (strcmp(cmd, "read32") == 0 || strcmp(cmd, "read") == 0) {
		uint32_t off = 0;
		unsigned count = 1;
		if (!arg1 || !parse_u32(arg1, &off) || (off & 3)) {
			fprintf(stderr, "dreamgpu: read32 needs an aligned offset\n");
			rc = 2;
		} else {
			if (arg2) {
				uint32_t n = 0;
				if (!parse_u32(arg2, &n) || n == 0 || n > 256) {
					fprintf(stderr, "dreamgpu: bad read count\n");
					return 2;
				}
				count = n;
			}
			rc = cmd_read32(off, count);
		}
	} else if (strcmp(cmd, "write32") == 0 || strcmp(cmd, "write") == 0) {
		uint32_t off = 0, val = 0;
		if (!arg1 || !arg2 || !parse_u32(arg1, &off) ||
		    !parse_u32(arg2, &val)) {
			fprintf(stderr, "dreamgpu: write32 needs <offset> <value>\n");
			rc = 2;
		} else {
			rc = cmd_write32(off, val, force);
		}
	} else if (strcmp(cmd, "power") == 0) {
		if (!arg1) {
			fprintf(stderr, "dreamgpu: power needs on|off\n");
			rc = 2;
		} else {
			rc = cmd_power(arg1);
		}
	} else if (strcmp(cmd, "job") == 0) {
		rc = cmd_job(submit, force);
	} else if (strcmp(cmd, "selftest") == 0) {
		rc = cmd_selftest();
	} else {
		fprintf(stderr, "dreamgpu: unknown command '%s'\n\n", cmd);
		usage(argv[0]);
		rc = 2;
	}

	/* Every command powers down itself unless --keep-on. */
	IOServiceClose(g_conn);
	IOObjectRelease(g_service);
	return rc;
}
