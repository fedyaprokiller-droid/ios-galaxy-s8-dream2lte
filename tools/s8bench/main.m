/*
 * S8Bench - autonomous diagnostics for the Galaxy S8/S8+ iOS port.
 *
 * Objective-C only, no storyboards and no .xcodeproj: the CI job in
 * .github/workflows/build-s8bench.yml compiles this file with
 * xcrun -sdk iphoneos clang and ad-hoc signs the resulting bundle.
 *
 * Tabs:
 *   1 System       - live per-core load, RAM/compression, uptime, panel, Metal
 *   2 UI & Render  - CADisplayLink FPS plus gradient/blur/shadow/texture stress
 *   3 Touch & Metal- pixel-exact multitouch grid and an optional MTKView
 *   4 Hardware/IO  - battery, Wi-Fi/en0, network, side buttons, camera
 *   5 IPA Installer- import, unpack, install and register .ipa bundles
 */

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <Metal/Metal.h>
#import <MetalKit/MetalKit.h>
#import <AVFoundation/AVFoundation.h>
#import <SystemConfiguration/SystemConfiguration.h>
#import <SystemConfiguration/CaptiveNetwork.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <zlib.h>
#import <simd/simd.h>
#import <mach/mach.h>
#import <mach/host_info.h>
#import <mach/processor_info.h>
#import <mach/vm_statistics.h>
#import <ifaddrs.h>
#import <arpa/inet.h>
#import <net/if.h>
#import <sys/stat.h>
#import <sys/sysctl.h>
#import <sys/utsname.h>
#import <spawn.h>
#import <errno.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#import <unistd.h>
#import <sys/wait.h>

extern char **environ;

#pragma mark - Small helpers

static UIColor *S8Background(void)
{
	return [UIColor colorWithRed:0.035f green:0.043f blue:0.060f alpha:1.0f];
}

static UIColor *S8CardColor(void)
{
	return [UIColor colorWithRed:0.085f green:0.098f blue:0.125f alpha:1.0f];
}

static UILabel *S8Label(NSString *text, CGFloat size, UIFontWeight weight, UIColor *color)
{
	UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
	label.text = text;
	label.font = [UIFont systemFontOfSize:size weight:weight];
	label.textColor = color ?: [UIColor labelColor];
	label.numberOfLines = 0;
	label.adjustsFontSizeToFitWidth = NO;
	return label;
}

static UIView *S8Card(NSString *title, NSArray<UIView *> *rows)
{
	UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
	card.backgroundColor = S8CardColor();
	card.layer.cornerRadius = 14.0f;
	card.layer.cornerCurve = kCACornerCurveContinuous;

	UILabel *heading = S8Label(title, 13.0f, UIFontWeightSemibold, [UIColor secondaryLabelColor]);
	heading.text = [title uppercaseString];

	NSMutableArray<UIView *> *all = [NSMutableArray arrayWithObject:heading];
	if (rows.count != 0) {
		[all addObjectsFromArray:rows];
	}

	UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:all];
	stack.axis = UILayoutConstraintAxisVertical;
	stack.spacing = 9.0f;
	stack.translatesAutoresizingMaskIntoConstraints = NO;
	[card addSubview:stack];
	[NSLayoutConstraint activateConstraints:@[
		[stack.topAnchor constraintEqualToAnchor:card.topAnchor constant:13.0f],
		[stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:14.0f],
		[stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-14.0f],
		[stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-13.0f],
	]];
	return card;
}

static UIScrollView *S8ScrollStack(UIViewController *vc, UIStackView **outStack)
{
	UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:CGRectZero];
	scroll.translatesAutoresizingMaskIntoConstraints = NO;
	scroll.alwaysBounceVertical = YES;
	scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
	[vc.view addSubview:scroll];

	UIStackView *stack = [[UIStackView alloc] initWithFrame:CGRectZero];
	stack.translatesAutoresizingMaskIntoConstraints = NO;
	stack.axis = UILayoutConstraintAxisVertical;
	stack.spacing = 12.0f;
	[scroll addSubview:stack];

	UILayoutGuide *safe = vc.view.safeAreaLayoutGuide;
	[NSLayoutConstraint activateConstraints:@[
		[scroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
		[scroll.leadingAnchor constraintEqualToAnchor:vc.view.leadingAnchor],
		[scroll.trailingAnchor constraintEqualToAnchor:vc.view.trailingAnchor],
		[scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
		[stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:12.0f],
		[stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:14.0f],
		[stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-14.0f],
		[stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-18.0f],
		[stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-28.0f],
	]];
	if (outStack != NULL) {
		*outStack = stack;
	}
	return scroll;
}

static NSString *S8SysctlString(const char *name)
{
	char buf[256] = {0};
	size_t len = sizeof(buf) - 1;
	if (sysctlbyname(name, buf, &len, NULL, 0) != 0) {
		return @"?";
	}
	buf[len] = '\0';
	return [NSString stringWithUTF8String:buf] ?: @"?";
}

static uint64_t S8SysctlU64(const char *name)
{
	uint64_t value = 0;
	size_t len = sizeof(value);
	if (sysctlbyname(name, &value, &len, NULL, 0) != 0) {
		return 0;
	}
	return value;
}

static NSString *S8Bytes(uint64_t bytes)
{
	const double kb = 1024.0;
	if (bytes >= (uint64_t)1024 * 1024 * 1024) {
		return [NSString stringWithFormat:@"%.2f GiB", (double)bytes / (kb * kb * kb)];
	}
	return [NSString stringWithFormat:@"%.1f MiB", (double)bytes / (kb * kb)];
}

static NSString *S8Uptime(void)
{
	NSTimeInterval up = NSProcessInfo.processInfo.systemUptime;
	long total = (long)up;
	long days = total / 86400;
	long hours = (total % 86400) / 3600;
	long mins = (total % 3600) / 60;
	long secs = total % 60;
	if (days > 0) {
		return [NSString stringWithFormat:@"%ld d %02ld:%02ld:%02ld", days, hours, mins, secs];
	}
	return [NSString stringWithFormat:@"%02ld:%02ld:%02ld", hours, mins, secs];
}

static int S8Run(NSArray<NSString *> *args)
{
	if (args.count == 0) {
		return -1;
	}
	NSMutableArray<NSString *> *safe = [NSMutableArray array];
	for (NSString *arg in args) {
		[safe addObject:arg ?: @""];
	}
	char **argv = calloc(safe.count + 1, sizeof(char *));
	for (NSUInteger i = 0; i < safe.count; i++) {
		argv[i] = strdup(safe[i].fileSystemRepresentation);
	}
	posix_spawn_file_actions_t actions;
	posix_spawn_file_actions_init(&actions);
	posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);
	posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0);
	pid_t pid = 0;
	int rc = posix_spawn(&pid, argv[0], &actions, NULL, argv, environ);
	posix_spawn_file_actions_destroy(&actions);
	for (NSUInteger i = 0; i < safe.count; i++) {
		free(argv[i]);
	}
	free(argv);
	if (rc != 0) {
		return -rc;
	}
	int status = 0;
	if (waitpid(pid, &status, 0) < 0) {
		return -errno;
	}
	if (WIFEXITED(status)) {
		return WEXITSTATUS(status);
	}
	return -1;
}

#pragma mark - Tab 1: System

@interface SystemViewController : UIViewController
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, strong) UILabel *summaryLabel;
@property (nonatomic, strong) UILabel *memoryLabel;
@property (nonatomic, strong) UILabel *uptimeLabel;
@property (nonatomic, strong) UILabel *screenLabel;
@property (nonatomic, strong) UILabel *gpuLabel;
@property (nonatomic, strong) NSMutableArray<UILabel *> *coreLabels;
@property (nonatomic, strong) NSMutableArray<UIProgressView *> *coreBars;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *previousBusy;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *previousTotal;
@end

@implementation SystemViewController

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = @"System";
	self.view.backgroundColor = S8Background();
	self.coreLabels = [NSMutableArray array];
	self.coreBars = [NSMutableArray array];
	self.previousBusy = [NSMutableArray array];
	self.previousTotal = [NSMutableArray array];

	UIStackView *stack = nil;
	S8ScrollStack(self, &stack);

	self.summaryLabel = S8Label(@"", 17.0f, UIFontWeightSemibold, [UIColor labelColor]);
	self.memoryLabel = S8Label(@"", 13.0f, UIFontWeightRegular, [UIColor secondaryLabelColor]);
	self.uptimeLabel = S8Label(@"", 13.0f, UIFontWeightRegular, [UIColor secondaryLabelColor]);
	self.screenLabel = S8Label(@"", 13.0f, UIFontWeightRegular, [UIColor secondaryLabelColor]);
	self.gpuLabel = S8Label(@"", 13.0f, UIFontWeightRegular, [UIColor secondaryLabelColor]);

	[stack addArrangedSubview:S8Card(@"Device", @[self.summaryLabel, self.uptimeLabel, self.screenLabel, self.gpuLabel])];

	NSMutableArray<UIView *> *coreRows = [NSMutableArray array];
	int ncpu = 0;
	size_t ncpuLen = sizeof(ncpu);
	if (sysctlbyname("hw.ncpu", &ncpu, &ncpuLen, NULL, 0) != 0 || ncpu <= 0) {
		ncpu = 8;
	}
	if (ncpu > 16) {
		ncpu = 16;
	}
	for (int i = 0; i < ncpu; i++) {
		UILabel *name = S8Label([NSString stringWithFormat:@"CPU%d", i], 12.0f, UIFontWeightMedium, [UIColor secondaryLabelColor]);
		[name.widthAnchor constraintEqualToConstant:46.0f].active = YES;
		UIProgressView *bar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
		bar.progressTintColor = [UIColor colorWithRed:0.24f green:0.82f blue:0.88f alpha:1.0f];
		bar.trackTintColor = [UIColor colorWithWhite:1.0f alpha:0.10f];
		bar.progress = 0.0f;
		[bar.heightAnchor constraintEqualToConstant:6.0f].active = YES;
		[bar setContentHuggingPriority:1.0f forAxis:UILayoutConstraintAxisHorizontal];
		UILabel *pct = S8Label(@"0%", 12.0f, UIFontWeightSemibold, [UIColor labelColor]);
		pct.textAlignment = NSTextAlignmentRight;
		[pct.widthAnchor constraintEqualToConstant:44.0f].active = YES;
		UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[name, bar, pct]];
		row.axis = UILayoutConstraintAxisHorizontal;
		row.spacing = 8.0f;
		row.alignment = UIStackViewAlignmentCenter;
		[self.coreLabels addObject:pct];
		[self.coreBars addObject:bar];
		[coreRows addObject:row];
	}
	[stack addArrangedSubview:S8Card(@"Live CPU load", coreRows)];
	[stack addArrangedSubview:S8Card(@"Memory", @[self.memoryLabel])];

	self.timer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self selector:@selector(refresh) userInfo:nil repeats:YES];
	[self refresh];
}

- (void)viewWillAppear:(BOOL)animated
{
	[super viewWillAppear:animated];
	if (self.timer == nil) {
		self.timer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self selector:@selector(refresh) userInfo:nil repeats:YES];
	}
	[self refresh];
}

- (void)viewWillDisappear:(BOOL)animated
{
	[super viewWillDisappear:animated];
	[self.timer invalidate];
	self.timer = nil;
}

- (void)dealloc
{
	[_timer invalidate];
}

- (void)refresh
{
	int ncpu = 0;
	size_t len = sizeof(ncpu);
	sysctlbyname("hw.ncpu", &ncpu, &len, NULL, 0);
	int active = 0;
	len = sizeof(active);
	sysctlbyname("hw.activecpu", &active, &len, NULL, 0);
	uint64_t memsize = S8SysctlU64("hw.memsize");
	NSString *machine = S8SysctlString("hw.machine");
	NSString *model = S8SysctlString("hw.model");

	self.summaryLabel.text = [NSString stringWithFormat:@"%@ / %@  ·  %d cores (%d active)",
	                          machine, model, ncpu, active];

	host_t host = mach_host_self();
	vm_size_t pageSize = 0;
	host_page_size(host, &pageSize);
	vm_statistics64_data_t vmstat;
	mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
	if (host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vmstat, &count) == KERN_SUCCESS) {
		uint64_t activeB = (uint64_t)vmstat.active_count * pageSize;
		uint64_t inactiveB = (uint64_t)vmstat.inactive_count * pageSize;
		uint64_t wiredB = (uint64_t)vmstat.wire_count * pageSize;
		uint64_t freeB = (uint64_t)vmstat.free_count * pageSize;
		uint64_t compressedB = (uint64_t)vmstat.compressor_page_count * pageSize;
		self.memoryLabel.text = [NSString stringWithFormat:
			@"Physical: %@ total\nActive: %@   Inactive: %@\nWired: %@   Free: %@\nCompressed: %@",
			S8Bytes(memsize), S8Bytes(activeB), S8Bytes(inactiveB),
			S8Bytes(wiredB), S8Bytes(freeB), S8Bytes(compressedB)];
	} else {
		self.memoryLabel.text = [NSString stringWithFormat:@"Physical: %@ (VM stats unavailable)", S8Bytes(memsize)];
	}

	self.uptimeLabel.text = [NSString stringWithFormat:@"Uptime: %@", S8Uptime()];

	UIScreen *screen = UIScreen.mainScreen;
	CGSize points = screen.bounds.size;
	CGSize native = screen.nativeBounds.size;
	self.screenLabel.text = [NSString stringWithFormat:
		@"Panel: %.0f x %.0f pt @ %.0fx  (native %.0f x %.0f px)",
		points.width, points.height, screen.scale, native.width, native.height];

	id<MTLDevice> device = MTLCreateSystemDefaultDevice();
	if (device != nil) {
		self.gpuLabel.text = [NSString stringWithFormat:@"Metal: %@", device.name];
	} else {
		self.gpuLabel.text = @"Metal: Software / No Metal";
	}

	[self refreshCores];
}

- (void)refreshCores
{
	natural_t cpuCount = 0;
	processor_info_array_t info = NULL;
	mach_msg_type_number_t infoCount = 0;
	if (host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount) != KERN_SUCCESS || info == NULL) {
		return;
	}
	processor_cpu_load_info_t loads = (processor_cpu_load_info_t)info;
	NSMutableArray<NSNumber *> *busy = [NSMutableArray arrayWithCapacity:cpuCount];
	NSMutableArray<NSNumber *> *total = [NSMutableArray arrayWithCapacity:cpuCount];

	for (natural_t i = 0; i < cpuCount; i++) {
		uint64_t user = loads[i].cpu_ticks[CPU_STATE_USER];
		uint64_t system = loads[i].cpu_ticks[CPU_STATE_SYSTEM];
		uint64_t nice = loads[i].cpu_ticks[CPU_STATE_NICE];
		uint64_t idle = loads[i].cpu_ticks[CPU_STATE_IDLE];
		uint64_t busyTicks = user + system + nice;
		uint64_t totalTicks = busyTicks + idle;
		double percent = 0.0;
		if (i < self.previousBusy.count && i < self.previousTotal.count) {
			uint64_t previousBusy = self.previousBusy[i].unsignedLongLongValue;
			uint64_t previousTotal = self.previousTotal[i].unsignedLongLongValue;
			if (totalTicks > previousTotal) {
				percent = 100.0 * (double)(busyTicks - previousBusy) / (double)(totalTicks - previousTotal);
			}
		}
		if (percent < 0.0) {
			percent = 0.0;
		}
		if (percent > 100.0) {
			percent = 100.0;
		}
		[busy addObject:@(busyTicks)];
		[total addObject:@(totalTicks)];
		if (i < self.coreBars.count) {
			self.coreBars[i].progress = (float)(percent / 100.0);
			self.coreLabels[i].text = [NSString stringWithFormat:@"%.0f%%", percent];
		}
	}
	vm_deallocate(mach_task_self(), (vm_address_t)info, infoCount * sizeof(integer_t));
	self.previousBusy = busy;
	self.previousTotal = total;
}

@end

#pragma mark - Tab 2: UI & Render

@interface GradientDemoView : UIView
- (void)setAnimating:(BOOL)animating;
@end

@implementation GradientDemoView
+ (Class)layerClass
{
	return [CAGradientLayer class];
}

- (instancetype)initWithFrame:(CGRect)frame
{
	self = [super initWithFrame:frame];
	if (self != nil) {
		CAGradientLayer *gradient = (CAGradientLayer *)self.layer;
		gradient.colors = @[
			(id)[UIColor colorWithRed:0.96f green:0.22f blue:0.42f alpha:1.0f].CGColor,
			(id)[UIColor colorWithRed:0.99f green:0.66f blue:0.20f alpha:1.0f].CGColor,
			(id)[UIColor colorWithRed:0.16f green:0.78f blue:0.88f alpha:1.0f].CGColor,
			(id)[UIColor colorWithRed:0.42f green:0.34f blue:0.96f alpha:1.0f].CGColor,
		];
		gradient.startPoint = CGPointMake(0.0, 0.0);
		gradient.endPoint = CGPointMake(1.0, 1.0);
		gradient.locations = @[@0.0, @0.33, @0.66, @1.0];
		self.layer.cornerRadius = 12.0f;
		self.clipsToBounds = YES;
	}
	return self;
}

- (void)layoutSubviews
{
	[super layoutSubviews];
	((CAGradientLayer *)self.layer).frame = self.bounds;
}

- (void)setAnimating:(BOOL)animating
{
	CAGradientLayer *gradient = (CAGradientLayer *)self.layer;
	if (!animating) {
		[gradient removeAnimationForKey:@"s8bench.locations"];
		return;
	}
	CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:@"locations"];
	animation.fromValue = @[@0.0, @0.12, @0.22, @1.0];
	animation.toValue = @[@0.0, @0.70, @0.82, @1.0];
	animation.duration = 2.4;
	animation.autoreverses = YES;
	animation.repeatCount = INFINITY;
	animation.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
	[gradient addAnimation:animation forKey:@"s8bench.locations"];
}
@end

static UIImage *S8CheckerImage(void)
{
	static UIImage *image = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		CGSize size = CGSizeMake(160.0, 160.0);
		UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
		image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
			CGContextRef ctx = context.CGContext;
			UIColor *a = [UIColor colorWithRed:0.08f green:0.10f blue:0.14f alpha:1.0f];
			UIColor *b = [UIColor colorWithRed:0.18f green:0.55f blue:0.82f alpha:1.0f];
			for (int y = 0; y < 4; y++) {
				for (int x = 0; x < 4; x++) {
					[( ((x + y) & 1) ? a : b ) setFill];
					CGContextFillRect(ctx, CGRectMake(x * 40.0, y * 40.0, 40.0, 40.0));
				}
			}
			CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithWhite:1.0 alpha:0.25].CGColor);
			CGContextSetLineWidth(ctx, 2.0);
			CGContextStrokeRect(ctx, CGRectMake(1, 1, 158, 158));
		}];
	});
	return image;
}

@interface TextureDemoView : UIView
@property (nonatomic, strong) UIImageView *imageView;
@property (nonatomic, assign) NSTimeInterval startTime;
- (void)tick:(NSTimeInterval)now;
@end

@implementation TextureDemoView

- (instancetype)initWithFrame:(CGRect)frame
{
	self = [super initWithFrame:frame];
	if (self != nil) {
		self.backgroundColor = [UIColor blackColor];
		self.clipsToBounds = YES;
		self.layer.cornerRadius = 12.0f;
		_imageView = [[UIImageView alloc] initWithImage:S8CheckerImage()];
		_imageView.contentMode = UIViewContentModeScaleToFill;
		[self addSubview:_imageView];
		_startTime = CACurrentMediaTime();
	}
	return self;
}

- (void)layoutSubviews
{
	[super layoutSubviews];
	CGSize size = CGSizeMake(self.bounds.size.width * 1.7, self.bounds.size.height * 1.7);
	self.imageView.bounds = CGRectMake(0, 0, size.width, size.height);
	self.imageView.center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
}

- (void)tick:(NSTimeInterval)now
{
	CGFloat angle = (CGFloat)(now - self.startTime) * 0.35f;
	self.imageView.transform = CGAffineTransformMakeRotation(angle);
	CGFloat offset = sin((now - self.startTime) * 0.9) * 24.0f;
	self.imageView.center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds) + offset);
}
@end

@interface RenderViewController : UIViewController
@property (nonatomic, strong) CADisplayLink *displayLink;
@property (nonatomic, strong) UILabel *fpsLabel;
@property (nonatomic, strong) GradientDemoView *gradientView;
@property (nonatomic, strong) UIVisualEffectView *blurView;
@property (nonatomic, strong) TextureDemoView *textureView;
@property (nonatomic, strong) NSMutableArray<UIView *> *shadowCards;
@property (nonatomic, assign) NSUInteger frameCount;
@property (nonatomic, assign) NSTimeInterval fpsWindowStart;
@property (nonatomic, assign) BOOL textureRunning;
@end

@implementation RenderViewController

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = @"UI & Render";
	self.view.backgroundColor = S8Background();
	self.shadowCards = [NSMutableArray array];

	UIStackView *stack = nil;
	S8ScrollStack(self, &stack);

	self.fpsLabel = S8Label(@"FPS: --", 30.0f, UIFontWeightBold, [UIColor colorWithRed:0.24f green:0.82f blue:0.88f alpha:1.0f]);
	[stack addArrangedSubview:S8Card(@"Display link", @[self.fpsLabel])];

	self.gradientView = [[GradientDemoView alloc] initWithFrame:CGRectZero];
	[self.gradientView.heightAnchor constraintEqualToConstant:150.0f].active = YES;
	UISwitch *gradientSwitch = [[UISwitch alloc] init];
	[gradientSwitch addTarget:self action:@selector(gradientChanged:) forControlEvents:UIControlEventValueChanged];
	UIStackView *gradientRow = [[UIStackView alloc] initWithArrangedSubviews:@[
		S8Label(@"Animated gradients", 14.0f, UIFontWeightRegular, [UIColor labelColor]), gradientSwitch
	]];
	gradientRow.axis = UILayoutConstraintAxisHorizontal;
	gradientRow.alignment = UIStackViewAlignmentCenter;
	[stack addArrangedSubview:S8Card(@"CAGradientLayer", @[gradientRow, self.gradientView])];

	self.blurView = [[UIVisualEffectView alloc] initWithEffect:nil];
	self.blurView.layer.cornerRadius = 12.0f;
	self.blurView.clipsToBounds = YES;
	[self.blurView.heightAnchor constraintEqualToConstant:110.0f].active = YES;
	UILabel *blurLabel = S8Label(@"UIVisualEffectView blur", 14.0f, UIFontWeightMedium, [UIColor whiteColor]);
	blurLabel.textAlignment = NSTextAlignmentCenter;
	blurLabel.translatesAutoresizingMaskIntoConstraints = NO;
	[self.blurView.contentView addSubview:blurLabel];
	[NSLayoutConstraint activateConstraints:@[
		[blurLabel.centerXAnchor constraintEqualToAnchor:self.blurView.contentView.centerXAnchor],
		[blurLabel.centerYAnchor constraintEqualToAnchor:self.blurView.contentView.centerYAnchor],
	]];
	UISwitch *blurSwitch = [[UISwitch alloc] init];
	[blurSwitch addTarget:self action:@selector(blurChanged:) forControlEvents:UIControlEventValueChanged];
	UIStackView *blurRow = [[UIStackView alloc] initWithArrangedSubviews:@[
		S8Label(@"Blur effect", 14.0f, UIFontWeightRegular, [UIColor labelColor]), blurSwitch
	]];
	blurRow.axis = UILayoutConstraintAxisHorizontal;
	blurRow.alignment = UIStackViewAlignmentCenter;
	[stack addArrangedSubview:S8Card(@"Blur", @[blurRow, self.blurView])];

	UIScrollView *shadowScroll = [[UIScrollView alloc] initWithFrame:CGRectZero];
	shadowScroll.showsHorizontalScrollIndicator = NO;
	[shadowScroll.heightAnchor constraintEqualToConstant:205.0f].active = YES;
	UIView *shadowContent = [[UIView alloc] initWithFrame:CGRectZero];
	shadowContent.translatesAutoresizingMaskIntoConstraints = NO;
	[shadowScroll addSubview:shadowContent];
	[NSLayoutConstraint activateConstraints:@[
		[shadowContent.leadingAnchor constraintEqualToAnchor:shadowScroll.contentLayoutGuide.leadingAnchor],
		[shadowContent.topAnchor constraintEqualToAnchor:shadowScroll.contentLayoutGuide.topAnchor],
		[shadowContent.bottomAnchor constraintEqualToAnchor:shadowScroll.contentLayoutGuide.bottomAnchor],
		[shadowContent.heightAnchor constraintEqualToAnchor:shadowScroll.frameLayoutGuide.heightAnchor],
	]];
	for (int i = 0; i < 20; i++) {
		UIView *card = [[UIView alloc] initWithFrame:CGRectMake((CGFloat)i * 148.0f, 8.0f, 136.0f, 176.0f)];
		card.backgroundColor = [UIColor colorWithRed:0.12f + 0.008f * i green:0.14f + 0.006f * i blue:0.20f alpha:1.0f];
		card.layer.cornerRadius = 16.0f;
		card.layer.shadowColor = [UIColor colorWithRed:0.25f green:0.72f blue:1.0f alpha:1.0f].CGColor;
		card.layer.shadowOpacity = 0.0f;
		card.layer.shadowOffset = CGSizeMake(0.0, 10.0);
		card.layer.shadowRadius = 12.0f;
		card.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:card.bounds cornerRadius:16.0f].CGPath;
		UILabel *label = S8Label([NSString stringWithFormat:@"CARD %02d", i + 1], 14.0f, UIFontWeightSemibold, [UIColor whiteColor]);
		label.textAlignment = NSTextAlignmentCenter;
		label.translatesAutoresizingMaskIntoConstraints = NO;
		[card addSubview:label];
		[NSLayoutConstraint activateConstraints:@[
			[label.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
			[label.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
		]];
		[shadowContent addSubview:card];
		[self.shadowCards addObject:card];
	}
	CGFloat width = 20.0f * 148.0f;
	[shadowContent.widthAnchor constraintEqualToConstant:width].active = YES;
	UISwitch *shadowSwitch = [[UISwitch alloc] init];
	[shadowSwitch addTarget:self action:@selector(shadowChanged:) forControlEvents:UIControlEventValueChanged];
	UIStackView *shadowRow = [[UIStackView alloc] initWithArrangedSubviews:@[
		S8Label(@"20 animated shadow cards", 14.0f, UIFontWeightRegular, [UIColor labelColor]), shadowSwitch
	]];
	shadowRow.axis = UILayoutConstraintAxisHorizontal;
	shadowRow.alignment = UIStackViewAlignmentCenter;
	[stack addArrangedSubview:S8Card(@"Dynamic shadows", @[shadowRow, shadowScroll])];

	self.textureView = [[TextureDemoView alloc] initWithFrame:CGRectZero];
	[self.textureView.heightAnchor constraintEqualToConstant:150.0f].active = YES;
	UISwitch *textureSwitch = [[UISwitch alloc] init];
	[textureSwitch addTarget:self action:@selector(textureChanged:) forControlEvents:UIControlEventValueChanged];
	UIStackView *textureRow = [[UIStackView alloc] initWithArrangedSubviews:@[
		S8Label(@"Rotate / scroll texture", 14.0f, UIFontWeightRegular, [UIColor labelColor]), textureSwitch
	]];
	textureRow.axis = UILayoutConstraintAxisHorizontal;
	textureRow.alignment = UIStackViewAlignmentCenter;
	[stack addArrangedSubview:S8Card(@"Texture", @[textureRow, self.textureView])];

	self.fpsWindowStart = CACurrentMediaTime();
}

- (void)viewDidAppear:(BOOL)animated
{
	[super viewDidAppear:animated];
	if (self.displayLink == nil) {
		self.displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
		[self.displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
	}
}

- (void)viewWillDisappear:(BOOL)animated
{
	[super viewWillDisappear:animated];
	[self.displayLink invalidate];
	self.displayLink = nil;
}

- (void)tick:(CADisplayLink *)link
{
	NSTimeInterval now = CACurrentMediaTime();
	self.frameCount++;
	NSTimeInterval elapsed = now - self.fpsWindowStart;
	if (elapsed >= 0.5) {
		double fps = (double)self.frameCount / elapsed;
		self.fpsLabel.text = [NSString stringWithFormat:@"FPS: %.1f", fps];
		self.frameCount = 0;
		self.fpsWindowStart = now;
	}
	if (self.textureRunning) {
		[self.textureView tick:now];
	}
}

- (void)gradientChanged:(UISwitch *)sender
{
	[self.gradientView setAnimating:sender.isOn];
}

- (void)blurChanged:(UISwitch *)sender
{
	self.blurView.effect = sender.isOn ? [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark] : nil;
}

- (void)shadowChanged:(UISwitch *)sender
{
	[self.shadowCards enumerateObjectsUsingBlock:^(UIView *card, NSUInteger index, BOOL *stop) {
		card.layer.shadowOpacity = sender.isOn ? 0.85f : 0.0f;
		if (sender.isOn) {
			CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:@"shadowRadius"];
			animation.fromValue = @4.0;
			animation.toValue = @30.0;
			animation.duration = 1.1 + 0.06 * (double)index;
			animation.autoreverses = YES;
			animation.repeatCount = INFINITY;
			[card.layer addAnimation:animation forKey:@"s8bench.shadow"];
		} else {
			[card.layer removeAnimationForKey:@"s8bench.shadow"];
			card.layer.shadowRadius = 12.0f;
		}
	}];
}

- (void)textureChanged:(UISwitch *)sender
{
	self.textureRunning = sender.isOn;
}

@end

#pragma mark - Tab 3: Touch & Metal

@interface TouchGridView : UIView
@property (nonatomic, strong) NSMutableDictionary<NSValue *, UIColor *> *activeTouches;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *trails;
@property (nonatomic, strong) CADisplayLink *displayLink;
@property (nonatomic, copy) void (^touchHandler)(NSUInteger count, CGPoint point);
- (instancetype)initWithFrame:(CGRect)frame;
- (void)startAnimation;
- (void)stopAnimation;
@end

@implementation TouchGridView

- (instancetype)initWithFrame:(CGRect)frame
{
	self = [super initWithFrame:frame];
	if (self != nil) {
		self.backgroundColor = [UIColor blackColor];
		self.multipleTouchEnabled = YES;
		self.userInteractionEnabled = YES;
		self.activeTouches = [NSMutableDictionary dictionary];
		self.trails = [NSMutableArray array];
		self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.08].CGColor;
		self.layer.borderWidth = 1.0;
	}
	return self;
}

- (void)startAnimation
{
	if (self.displayLink != nil) {
		return;
	}
	self.displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
	[self.displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)stopAnimation
{
	[self.displayLink invalidate];
	self.displayLink = nil;
}

- (void)dealloc
{
	[_displayLink invalidate];
}

- (void)tick:(CADisplayLink *)link
{
	NSDate *now = [NSDate date];
	NSMutableArray *keep = [NSMutableArray array];
	for (NSDictionary *trail in self.trails) {
		if ([now timeIntervalSinceDate:trail[@"time"]] < 2.5) {
			[keep addObject:trail];
		}
	}
	if (keep.count != self.trails.count) {
		self.trails = keep;
	}
	[self setNeedsDisplay];
}

- (UIColor *)nextColor
{
	static NSArray<UIColor *> *palette = nil;
	static NSUInteger index = 0;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		palette = @[
			[UIColor colorWithRed:0.24f green:0.82f blue:0.88f alpha:1.0f],
			[UIColor colorWithRed:0.98f green:0.55f blue:0.30f alpha:1.0f],
			[UIColor colorWithRed:0.76f green:0.52f blue:1.00f alpha:1.0f],
			[UIColor colorWithRed:0.40f green:0.92f blue:0.52f alpha:1.0f],
			[UIColor colorWithRed:1.00f green:0.36f blue:0.52f alpha:1.0f],
		];
	});
	UIColor *color = palette[index % palette.count];
	index++;
	return color;
}

- (void)recordTouch:(UITouch *)touch ended:(BOOL)ended
{
	CGPoint point = [touch locationInView:self];
	NSValue *key = [NSValue valueWithNonretainedObject:touch];
	UIColor *color = self.activeTouches[key];
	if (color == nil) {
		color = [self nextColor];
		self.activeTouches[key] = color;
	}
	[self.trails addObject:@{ @"point": [NSValue valueWithCGPoint:point], @"color": color, @"time": [NSDate date] }];
	if (self.trails.count > 900) {
		[self.trails removeObjectsInRange:NSMakeRange(0, self.trails.count - 900)];
	}
	if (ended) {
		[self.activeTouches removeObjectForKey:key];
	}
	if (self.touchHandler != nil) {
		self.touchHandler(self.activeTouches.count, point);
	}
	[self setNeedsDisplay];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
	for (UITouch *touch in touches) {
		[self recordTouch:touch ended:NO];
	}
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
	for (UITouch *touch in touches) {
		[self recordTouch:touch ended:NO];
	}
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
	for (UITouch *touch in touches) {
		[self recordTouch:touch ended:YES];
	}
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
	for (UITouch *touch in touches) {
		[self recordTouch:touch ended:YES];
	}
}

- (void)drawRect:(CGRect)rect
{
	CGContextRef ctx = UIGraphicsGetCurrentContext();
	CGContextSetFillColorWithColor(ctx, [UIColor blackColor].CGColor);
	CGContextFillRect(ctx, rect);

	const CGFloat step = 60.0f;
	CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithWhite:1.0 alpha:0.10].CGColor);
	CGContextSetLineWidth(ctx, 0.5f);
	for (CGFloat x = 0.0; x <= CGRectGetWidth(rect); x += step) {
		CGContextMoveToPoint(ctx, x, 0.0);
		CGContextAddLineToPoint(ctx, x, CGRectGetHeight(rect));
	}
	for (CGFloat y = 0.0; y <= CGRectGetHeight(rect); y += step) {
		CGContextMoveToPoint(ctx, 0.0, y);
		CGContextAddLineToPoint(ctx, CGRectGetWidth(rect), y);
	}
	CGContextStrokePath(ctx);

	CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithWhite:1.0 alpha:0.18].CGColor);
	CGContextSetLineWidth(ctx, 1.0f);
	for (CGFloat x = 0.0; x <= CGRectGetWidth(rect); x += step * 4.0f) {
		CGContextMoveToPoint(ctx, x, 0.0);
		CGContextAddLineToPoint(ctx, x, CGRectGetHeight(rect));
	}
	for (CGFloat y = 0.0; y <= CGRectGetHeight(rect); y += step * 4.0f) {
		CGContextMoveToPoint(ctx, 0.0, y);
		CGContextAddLineToPoint(ctx, CGRectGetWidth(rect), y);
	}
	CGContextStrokePath(ctx);

	NSDate *now = [NSDate date];
	for (NSDictionary *trail in self.trails) {
		CGPoint point = [trail[@"point"] CGPointValue];
		UIColor *color = trail[@"color"];
		NSTimeInterval age = [now timeIntervalSinceDate:trail[@"time"]];
		CGFloat alpha = (CGFloat)MAX(0.0, 1.0 - age / 2.5) * 0.45f;
		CGContextSetFillColorWithColor(ctx, [color colorWithAlphaComponent:alpha].CGColor);
		CGContextFillEllipseInRect(ctx, CGRectMake(point.x - 22.0f, point.y - 22.0f, 44.0f, 44.0f));
	}

	for (NSValue *key in self.activeTouches) {
		UITouch *touch = (UITouch *)key.nonretainedObjectValue;
		if (touch == nil) {
			continue;
		}
		CGPoint point = [touch locationInView:self];
		UIColor *color = self.activeTouches[key];
		CGContextSetFillColorWithColor(ctx, [color colorWithAlphaComponent:0.22f].CGColor);
		CGContextFillEllipseInRect(ctx, CGRectMake(point.x - 34.0f, point.y - 34.0f, 68.0f, 68.0f));
		CGContextSetStrokeColorWithColor(ctx, color.CGColor);
		CGContextSetLineWidth(ctx, 2.0f);
		CGContextStrokeEllipseInRect(ctx, CGRectMake(point.x - 34.0f, point.y - 34.0f, 68.0f, 68.0f));
		CGContextSetStrokeColorWithColor(ctx, [UIColor whiteColor].CGColor);
		CGContextSetLineWidth(ctx, 1.0f);
		CGContextMoveToPoint(ctx, point.x - 10.0f, point.y);
		CGContextAddLineToPoint(ctx, point.x + 10.0f, point.y);
		CGContextMoveToPoint(ctx, point.x, point.y - 10.0f);
		CGContextAddLineToPoint(ctx, point.x, point.y + 10.0f);
		CGContextStrokePath(ctx);

		NSString *text = [NSString stringWithFormat:@"%.1f, %.1f", point.x, point.y];
		NSDictionary *attrs = @{
			NSFontAttributeName: [UIFont monospacedDigitSystemFontOfSize:11.0f weight:UIFontWeightMedium],
			NSForegroundColorAttributeName: [UIColor whiteColor],
			NSBackgroundColorAttributeName: [UIColor colorWithWhite:0.0 alpha:0.6],
		};
		[text drawAtPoint:CGPointMake(point.x + 40.0f, point.y - 24.0f) withAttributes:attrs];
	}
}

@end

@interface MetalTriangleRenderer : NSObject <MTKViewDelegate>
@property (nonatomic, strong) id<MTLCommandQueue> commandQueue;
@property (nonatomic, strong) id<MTLRenderPipelineState> pipeline;
@property (nonatomic, assign) NSTimeInterval startTime;
- (instancetype)initWithView:(MTKView *)view;
@end

@implementation MetalTriangleRenderer

- (instancetype)initWithView:(MTKView *)view
{
	self = [super init];
	if (self != nil) {
		id<MTLDevice> device = view.device;
		if (device == nil) {
			return nil;
		}
		_commandQueue = [device newCommandQueue];
		_startTime = CACurrentMediaTime();

		NSString *source =
			@"#include <metal_stdlib>\n"
			"using namespace metal;\n"
			"vertex float4 vmain(uint vid [[vertex_id]], constant float4x4 &m [[buffer(0)]]) {\n"
			"    float2 p[3] = { float2(0.0, 0.78), float2(-0.72, -0.55), float2(0.72, -0.55) };\n"
			"    return m * float4(p[vid], 0.0, 1.0);\n"
			"}\n"
			"fragment float4 fmain() {\n"
			"    return float4(0.24, 0.85, 1.0, 1.0);\n"
			"}\n";
		NSError *error = nil;
		id<MTLLibrary> library = [device newLibraryWithSource:source options:nil error:&error];
		if (library == nil) {
			NSLog(@"S8Bench: Metal library failed: %@", error);
			return nil;
		}
		MTLRenderPipelineDescriptor *descriptor = [[MTLRenderPipelineDescriptor alloc] init];
		descriptor.vertexFunction = [library newFunctionWithName:@"vmain"];
		descriptor.fragmentFunction = [library newFunctionWithName:@"fmain"];
		descriptor.colorAttachments[0].pixelFormat = view.colorPixelFormat;
		_pipeline = [device newRenderPipelineStateWithDescriptor:descriptor error:&error];
		if (_pipeline == nil) {
			NSLog(@"S8Bench: Metal pipeline failed: %@", error);
			return nil;
		}
	}
	return self;
}

- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size
{
	(void)view;
	(void)size;
}

- (void)drawInMTKView:(MTKView *)view
{
	if (self.pipeline == nil || view.currentDrawable == nil || view.currentRenderPassDescriptor == nil) {
		return;
	}
	NSTimeInterval now = CACurrentMediaTime();
	float angle = (float)(now - self.startTime) * 0.9f;
	float c = cosf(angle);
	float s = sinf(angle);
	simd_float4x4 matrix;
	matrix.columns[0] = simd_make_float4(c, s, 0.0f, 0.0f);
	matrix.columns[1] = simd_make_float4(-s, c, 0.0f, 0.0f);
	matrix.columns[2] = simd_make_float4(0.0f, 0.0f, 1.0f, 0.0f);
	matrix.columns[3] = simd_make_float4(0.0f, 0.0f, 0.0f, 1.0f);

	id<MTLCommandBuffer> buffer = [self.commandQueue commandBuffer];
	id<MTLRenderCommandEncoder> encoder = [buffer renderCommandEncoderWithDescriptor:view.currentRenderPassDescriptor];
	[encoder setRenderPipelineState:self.pipeline];
	[encoder setVertexBytes:&matrix length:sizeof(matrix) atIndex:0];
	[encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
	[encoder endEncoding];
	[buffer presentDrawable:view.currentDrawable];
	[buffer commit];
}

@end

@interface TouchMetalViewController : UIViewController
@property (nonatomic, strong) TouchGridView *grid;
@property (nonatomic, strong) UILabel *coordinateLabel;
@property (nonatomic, strong) MTKView *metalView;
@property (nonatomic, strong) MetalTriangleRenderer *renderer;
@property (nonatomic, strong) UIButton *metalButton;
@end

@implementation TouchMetalViewController

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = @"Touch & Metal";
	self.view.backgroundColor = [UIColor blackColor];

	self.grid = [[TouchGridView alloc] initWithFrame:self.view.bounds];
	self.grid.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	[self.view addSubview:self.grid];

	__weak typeof(self) weakSelf = self;
	self.grid.touchHandler = ^(NSUInteger count, CGPoint point) {
		__strong typeof(weakSelf) strongSelf = weakSelf;
		if (strongSelf == nil) {
			return;
		}
		strongSelf.coordinateLabel.text = [NSString stringWithFormat:
			@"%lu touch%@  ·  last %.1f, %.1f", (unsigned long)count,
			count == 1 ? @"" : @"es", point.x, point.y];
	};

	UIView *hud = [[UIView alloc] initWithFrame:CGRectZero];
	hud.translatesAutoresizingMaskIntoConstraints = NO;
	hud.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.55];
	hud.layer.cornerRadius = 12.0f;
	hud.userInteractionEnabled = NO;
	[self.view addSubview:hud];

	UILabel *title = S8Label(@"MULTITOUCH GRID", 13.0f, UIFontWeightBold, [UIColor whiteColor]);
	title.translatesAutoresizingMaskIntoConstraints = NO;
	self.coordinateLabel = S8Label(@"no touches yet", 12.0f, UIFontWeightRegular, [UIColor colorWithWhite:1.0 alpha:0.75]);
	self.coordinateLabel.translatesAutoresizingMaskIntoConstraints = NO;
	[hud addSubview:title];
	[hud addSubview:self.coordinateLabel];

	UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
	[NSLayoutConstraint activateConstraints:@[
		[hud.topAnchor constraintEqualToAnchor:safe.topAnchor constant:10.0f],
		[hud.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:14.0f],
		[hud.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-14.0f],
		[title.topAnchor constraintEqualToAnchor:hud.topAnchor constant:10.0f],
		[title.leadingAnchor constraintEqualToAnchor:hud.leadingAnchor constant:12.0f],
		[title.trailingAnchor constraintEqualToAnchor:hud.trailingAnchor constant:-12.0f],
		[self.coordinateLabel.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:4.0f],
		[self.coordinateLabel.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
		[self.coordinateLabel.trailingAnchor constraintEqualToAnchor:title.trailingAnchor],
		[self.coordinateLabel.bottomAnchor constraintEqualToAnchor:hud.bottomAnchor constant:-10.0f],
	]];

	self.metalButton = [UIButton buttonWithType:UIButtonTypeSystem];
	[self.metalButton setTitle:@"Start Metal triangle" forState:UIControlStateNormal];
	self.metalButton.titleLabel.font = [UIFont systemFontOfSize:14.0f weight:UIFontWeightSemibold];
	self.metalButton.backgroundColor = [UIColor colorWithRed:0.10f green:0.32f blue:0.44f alpha:0.9f];
	[self.metalButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
	self.metalButton.layer.cornerRadius = 10.0f;
	self.metalButton.translatesAutoresizingMaskIntoConstraints = NO;
	[self.metalButton addTarget:self action:@selector(toggleMetal) forControlEvents:UIControlEventTouchUpInside];
	[self.view addSubview:self.metalButton];
	[NSLayoutConstraint activateConstraints:@[
		[self.metalButton.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16.0f],
		[self.metalButton.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-16.0f],
		[self.metalButton.heightAnchor constraintEqualToConstant:44.0f],
		[self.metalButton.widthAnchor constraintEqualToConstant:190.0f],
	]];
}

- (void)viewDidAppear:(BOOL)animated
{
	[super viewDidAppear:animated];
	[self.grid startAnimation];
}

- (void)viewWillDisappear:(BOOL)animated
{
	[super viewWillDisappear:animated];
	[self.grid stopAnimation];
}

- (void)toggleMetal
{
	if (MTLCreateSystemDefaultDevice() == nil) {
		UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"No Metal device"
			message:@"MTLCreateSystemDefaultDevice() returned nil on this build." preferredStyle:UIAlertControllerStyleAlert];
		[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
		[self presentViewController:alert animated:YES completion:nil];
		return;
	}
	if (self.metalView == nil) {
		self.metalView = [[MTKView alloc] initWithFrame:CGRectMake(0, 0, 280, 280)];
		self.metalView.device = MTLCreateSystemDefaultDevice();
		self.metalView.colorPixelFormat = MTLPixelFormatBGRA8Unorm;
		self.metalView.clearColor = MTLClearColorMake(0.02, 0.03, 0.05, 1.0);
		self.metalView.preferredFramesPerSecond = 60;
		self.metalView.enableSetNeedsDisplay = NO;
		self.metalView.paused = NO;
		self.metalView.layer.cornerRadius = 14.0f;
		self.metalView.clipsToBounds = YES;
		self.metalView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.25].CGColor;
		self.metalView.layer.borderWidth = 1.0f;
		self.metalView.translatesAutoresizingMaskIntoConstraints = NO;
		self.renderer = [[MetalTriangleRenderer alloc] initWithView:self.metalView];
		self.metalView.delegate = self.renderer;
		self.metalView.hidden = YES;
		[self.view addSubview:self.metalView];
		UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
		[NSLayoutConstraint activateConstraints:@[
			[self.metalView.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
			[self.metalView.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor],
			[self.metalView.widthAnchor constraintEqualToConstant:280.0f],
			[self.metalView.heightAnchor constraintEqualToConstant:280.0f],
		]];
		[self.metalView.superview bringSubviewToFront:self.metalButton];
	}
	self.metalView.hidden = !self.metalView.hidden;
	self.metalView.paused = self.metalView.hidden;
	[self.metalButton setTitle:(self.metalView.hidden ? @"Start Metal triangle" : @"Stop Metal triangle") forState:UIControlStateNormal];
}

@end

#pragma mark - Tab 4: Hardware & I/O

@interface HardwareViewController : UIViewController
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, strong) UILabel *batteryLabel;
@property (nonatomic, strong) UILabel *networkLabel;
@property (nonatomic, strong) UILabel *wifiLabel;
@property (nonatomic, strong) UILabel *cameraLabel;
@property (nonatomic, strong) UITextView *logView;
@property (nonatomic, strong) UIView *previewContainer;
@property (nonatomic, strong) AVCaptureSession *session;
@property (nonatomic, strong) AVCaptureVideoPreviewLayer *previewLayer;
@end

@implementation HardwareViewController

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = @"Hardware & I/O";
	self.view.backgroundColor = S8Background();
	@try {
		UIDevice.currentDevice.batteryMonitoringEnabled = YES;
	} @catch (NSException *exception) {
		NSLog(@"S8Bench: battery monitoring unavailable: %@", exception.reason ?: exception.name);
	}

	UIStackView *stack = nil;
	S8ScrollStack(self, &stack);

	self.batteryLabel = S8Label(@"battery: ...", 14.0f, UIFontWeightRegular, [UIColor labelColor]);
	self.networkLabel = S8Label(@"network: ...", 14.0f, UIFontWeightRegular, [UIColor labelColor]);
	self.wifiLabel = S8Label(@"wi-fi: ...", 14.0f, UIFontWeightRegular, [UIColor labelColor]);
	self.cameraLabel = S8Label(@"camera: ...", 14.0f, UIFontWeightRegular, [UIColor labelColor]);

	UIButton *refresh = [UIButton buttonWithType:UIButtonTypeSystem];
	[refresh setTitle:@"Refresh" forState:UIControlStateNormal];
	refresh.titleLabel.font = [UIFont systemFontOfSize:14.0f weight:UIFontWeightSemibold];
	refresh.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
	refresh.layer.cornerRadius = 8.0f;
	[refresh.heightAnchor constraintEqualToConstant:38.0f].active = YES;
	[refresh addTarget:self action:@selector(refresh) forControlEvents:UIControlEventTouchUpInside];

	UIButton *ping = [UIButton buttonWithType:UIButtonTypeSystem];
	[ping setTitle:@"Ping apple.com" forState:UIControlStateNormal];
	ping.titleLabel.font = [UIFont systemFontOfSize:14.0f weight:UIFontWeightSemibold];
	ping.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
	ping.layer.cornerRadius = 8.0f;
	[ping.heightAnchor constraintEqualToConstant:38.0f].active = YES;
	[ping addTarget:self action:@selector(pingNetwork) forControlEvents:UIControlEventTouchUpInside];

	UIButton *camera = [UIButton buttonWithType:UIButtonTypeSystem];
	[camera setTitle:@"Toggle camera preview" forState:UIControlStateNormal];
	camera.titleLabel.font = [UIFont systemFontOfSize:14.0f weight:UIFontWeightSemibold];
	camera.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
	camera.layer.cornerRadius = 8.0f;
	[camera.heightAnchor constraintEqualToConstant:38.0f].active = YES;
	[camera addTarget:self action:@selector(toggleCamera) forControlEvents:UIControlEventTouchUpInside];

	UIStackView *buttons = [[UIStackView alloc] initWithArrangedSubviews:@[refresh, ping]];
	buttons.axis = UILayoutConstraintAxisHorizontal;
	buttons.distribution = UIStackViewDistributionFillEqually;
	buttons.spacing = 8.0f;

	[stack addArrangedSubview:S8Card(@"Power", @[self.batteryLabel])];
	[stack addArrangedSubview:S8Card(@"Network", @[self.networkLabel, self.wifiLabel, buttons])];
	[stack addArrangedSubview:S8Card(@"Cameras", @[self.cameraLabel, camera])];
	[stack addArrangedSubview:S8Card(@"Side buttons / lock", @[
		S8Label(@"Volume notifications and protected-data (lock) notifications are appended to the log below. The hardware power key is consumed by the SoC and is not exposed to apps.", 12.0f, UIFontWeightRegular, [UIColor secondaryLabelColor])
	])];

	self.previewContainer = [[UIView alloc] initWithFrame:CGRectZero];
	self.previewContainer.backgroundColor = [UIColor blackColor];
	self.previewContainer.layer.cornerRadius = 10.0f;
	self.previewContainer.clipsToBounds = YES;
	[self.previewContainer.heightAnchor constraintEqualToConstant:170.0f].active = YES;

	self.logView = [[UITextView alloc] initWithFrame:CGRectZero];
	self.logView.backgroundColor = [UIColor blackColor];
	self.logView.textColor = [UIColor colorWithRed:0.45f green:0.95f blue:0.55f alpha:1.0f];
	self.logView.font = [UIFont monospacedSystemFontOfSize:10.5f weight:UIFontWeightRegular];
	self.logView.editable = NO;
	self.logView.selectable = YES;
	self.logView.textContainerInset = UIEdgeInsetsMake(8, 8, 8, 8);
	self.logView.layer.cornerRadius = 10.0f;
	[self.logView.heightAnchor constraintEqualToConstant:190.0f].active = YES;

	[stack addArrangedSubview:S8Card(@"Camera preview", @[self.previewContainer])];
	[stack addArrangedSubview:S8Card(@"Event log", @[self.logView])];

	NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
	[center addObserver:self selector:@selector(volumeChanged:) name:@"AVSystemController_SystemVolumeDidChangeNotification" object:nil];
	[center addObserver:self selector:@selector(protectedDataChanged:) name:UIApplicationProtectedDataDidBecomeAvailable object:nil];
	[center addObserver:self selector:@selector(protectedDataChanged:) name:UIApplicationProtectedDataWillBecomeUnavailable object:nil];
	[center addObserver:self selector:@selector(batteryChanged:) name:UIDeviceBatteryStateDidChangeNotification object:nil];
	[center addObserver:self selector:@selector(batteryChanged:) name:UIDeviceBatteryLevelDidChangeNotification object:nil];

	[self appendLog:@"S8Bench hardware probe started"];
	[self refresh];
	self.timer = [NSTimer scheduledTimerWithTimeInterval:2.0 target:self selector:@selector(refresh) userInfo:nil repeats:YES];
}

- (void)viewWillAppear:(BOOL)animated
{
	[super viewWillAppear:animated];
	if (self.timer == nil) {
		self.timer = [NSTimer scheduledTimerWithTimeInterval:2.0 target:self selector:@selector(refresh) userInfo:nil repeats:YES];
	}
}

- (void)viewWillDisappear:(BOOL)animated
{
	[super viewWillDisappear:animated];
	[self.timer invalidate];
	self.timer = nil;
}

- (void)dealloc
{
	[_timer invalidate];
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	@try {
		[_session stopRunning];
	} @catch (NSException *exception) {
		NSLog(@"S8Bench: camera stop failed: %@", exception.reason ?: exception.name);
	}
}

- (void)viewDidLayoutSubviews
{
	[super viewDidLayoutSubviews];
	self.previewLayer.frame = self.previewContainer.bounds;
}

- (void)appendLog:(NSString *)format, ...
{
	va_list args;
	va_start(args, format);
	NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
	va_end(args);
	NSString *line = [NSString stringWithFormat:@"[%@] %@\n", [NSDateFormatter localizedStringFromDate:[NSDate date] dateStyle:NSDateFormatterNoStyle timeStyle:NSDateFormatterMediumStyle], message];
	dispatch_async(dispatch_get_main_queue(), ^{
		self.logView.text = [self.logView.text stringByAppendingString:line];
		NSRange range = NSMakeRange(self.logView.text.length, 0);
		[self.logView scrollRangeToVisible:range];
	});
	NSLog(@"S8Bench: %@", message);
}

- (void)batteryChanged:(NSNotification *)note
{
	(void)note;
	[self refreshBattery];
}

- (void)volumeChanged:(NSNotification *)note
{
	NSDictionary *info = note.userInfo;
	NSNumber *volume = info[@"AVSystemController_AudioVolumeNotificationParameter"];
	NSString *reason = info[@"AVSystemController_AudioVolumeChangeReasonNotificationParameter"];
	[self appendLog:@"volume event: %.2f (reason %@)", volume.doubleValue, reason ?: @"?"];
}

- (void)protectedDataChanged:(NSNotification *)note
{
	[self appendLog:@"%@ (power/lock proxy)", note.name];
}

- (void)refresh
{
	[self refreshBattery];
	[self refreshNetwork];
	[self refreshCameras];
}

- (void)refreshBattery
{
	@try {
		UIDevice *device = UIDevice.currentDevice;
		NSString *state = @"unknown";
		switch (device.batteryState) {
			case UIDeviceBatteryStateUnplugged: state = @"unplugged"; break;
			case UIDeviceBatteryStateCharging: state = @"charging"; break;
			case UIDeviceBatteryStateFull: state = @"full"; break;
			default: break;
		}
		NSMutableString *text = [NSMutableString stringWithFormat:@"UIDevice: %.0f%% · %@",
			device.batteryLevel < 0.0f ? -1.0 : device.batteryLevel * 100.0, state];

		@try {
			NSDictionary *iops = [self IOPSBatteryDescription];
			if (iops != nil) {
				NSNumber *current = iops[@"Current Capacity"];
				NSNumber *maximum = iops[@"Max Capacity"];
				NSNumber *charging = iops[@"Is Charging"];
				NSString *source = iops[@"Power Source State"];
				[text appendFormat:@"\nIOPS: %@/%@ · charging %@ · %@",
					current ?: @"?", maximum ?: @"?", charging.boolValue ? @"yes" : @"no", source ?: @"?"];
			} else {
				[text appendString:@"\nIOPS: unavailable (no power-source service)"];
			}
		} @catch (NSException *exception) {
			[text appendFormat:@"\nIOPS: failed (%@)", exception.reason ?: exception.name];
		}
		self.batteryLabel.text = text;
	} @catch (NSException *exception) {
		self.batteryLabel.text = [NSString stringWithFormat:@"battery probe failed: %@",
			exception.reason ?: exception.name];
	}
}

- (NSDictionary *)IOPSBatteryDescription
{
	@try {
		static void *handle = NULL;
		static dispatch_once_t once;
		static CFTypeRef (*copyInfo)(void) = NULL;
		static CFArrayRef (*copyList)(CFTypeRef) = NULL;
		static CFDictionaryRef (*getDescription)(CFTypeRef, CFTypeRef) = NULL;
		dispatch_once(&once, ^{
			handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
			if (handle != NULL) {
				copyInfo = (CFTypeRef (*)(void))dlsym(handle, "IOPSCopyPowerSourcesInfo");
				copyList = (CFArrayRef (*)(CFTypeRef))dlsym(handle, "IOPSCopyPowerSourcesList");
				getDescription = (CFDictionaryRef (*)(CFTypeRef, CFTypeRef))dlsym(handle, "IOPSGetPowerSourceDescription");
			}
		});
		if (copyInfo == NULL || copyList == NULL || getDescription == NULL) {
			return nil;
		}
		CFTypeRef info = copyInfo();
		if (info == NULL) {
			return nil;
		}
		CFArrayRef list = copyList(info);
		NSDictionary *result = nil;
		if (list != NULL) {
			NSArray *sources = CFBridgingRelease(list);
			for (id source in sources) {
				CFDictionaryRef description = getDescription(info, (__bridge CFTypeRef)source);
				if (description != NULL) {
					result = CFBridgingRelease(description);
					break;
				}
			}
		}
		CFRelease(info);
		return result;
	} @catch (NSException *exception) {
		NSLog(@"S8Bench: IOPS battery probe failed: %@", exception.reason ?: exception.name);
		return nil;
	}
}

- (void)refreshNetwork
{
	@try {
		NSMutableString *v4 = [NSMutableString string];
		NSMutableString *v6 = [NSMutableString string];
		struct ifaddrs *head = NULL;
		if (getifaddrs(&head) == 0) {
			for (struct ifaddrs *ifa = head; ifa != NULL; ifa = ifa->ifa_next) {
				if (ifa->ifa_addr == NULL) {
					continue;
				}
				NSString *name = [NSString stringWithUTF8String:ifa->ifa_name] ?: @"?";
				if (![name isEqualToString:@"en0"] && ![name isEqualToString:@"pdp_ip0"]) {
					continue;
				}
				char host[INET6_ADDRSTRLEN] = {0};
				if (ifa->ifa_addr->sa_family == AF_INET) {
					struct sockaddr_in *addr = (struct sockaddr_in *)ifa->ifa_addr;
					inet_ntop(AF_INET, &addr->sin_addr, host, sizeof(host));
					[v4 appendFormat:@"%@=%s ", name, host];
				} else if (ifa->ifa_addr->sa_family == AF_INET6) {
					struct sockaddr_in6 *addr = (struct sockaddr_in6 *)ifa->ifa_addr;
					inet_ntop(AF_INET6, &addr->sin6_addr, host, sizeof(host));
					[v6 appendFormat:@"%@=%s ", name, host];
				}
			}
			freeifaddrs(head);
		}
		SCNetworkReachabilityRef reachability = SCNetworkReachabilityCreateWithName(NULL, "apple.com");
		SCNetworkReachabilityFlags flags = 0;
		BOOL reachable = NO;
		if (reachability != NULL) {
			reachable = SCNetworkReachabilityGetFlags(reachability, &flags);
			CFRelease(reachability);
		}
		self.networkLabel.text = [NSString stringWithFormat:
			@"IPv4: %@\nIPv6: %@\nReachability: %@ (flags 0x%x)",
			v4.length ? v4 : @"none", v6.length ? v6 : @"none",
			reachable ? @"apple.com reachable" : @"no route", flags];

		@try {
			CFDictionaryRef wifi = CNCopyCurrentNetworkInfo(CFSTR("en0"));
			if (wifi != NULL) {
				NSDictionary *info = CFBridgingRelease(wifi);
				self.wifiLabel.text = [NSString stringWithFormat:@"Wi-Fi: %@ (%@) · en0",
					info[@"SSID"] ?: @"?", info[@"BSSID"] ?: @"?"];
			} else {
				self.wifiLabel.text = @"Wi-Fi: SSID unavailable (no entitlement / interface down)";
			}
		} @catch (NSException *exception) {
			self.wifiLabel.text = [NSString stringWithFormat:@"Wi-Fi: probe failed (%@)",
				exception.reason ?: exception.name];
		}
	} @catch (NSException *exception) {
		self.networkLabel.text = [NSString stringWithFormat:@"network probe failed: %@",
			exception.reason ?: exception.name];
		self.wifiLabel.text = @"Wi-Fi: unavailable";
	}
}

- (void)pingNetwork
{
	[self appendLog:@"ping https://captive.apple.com/hotspot-detect.html ..."];
	NSURL *url = [NSURL URLWithString:@"https://captive.apple.com/hotspot-detect.html"];
	NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
	request.timeoutInterval = 6.0;
	request.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
	NSTimeInterval start = CACurrentMediaTime();
	NSURLSessionDataTask *task = [NSURLSession.sharedSession dataTaskWithRequest:request
		completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
			NSTimeInterval elapsed = CACurrentMediaTime() - start;
			if (error != nil) {
				[self appendLog:@"ping failed in %.0f ms: %@", elapsed * 1000.0, error.localizedDescription];
			} else {
				NSInteger code = [(NSHTTPURLResponse *)response statusCode];
				[self appendLog:@"ping ok in %.0f ms: HTTP %ld, %lu bytes", elapsed * 1000.0, (long)code, (unsigned long)data.length];
			}
		}];
	[task resume];
}

- (void)refreshCameras
{
	@try {
		NSArray<AVCaptureDeviceType> *types = @[
			AVCaptureDeviceTypeBuiltInWideAngleCamera,
			AVCaptureDeviceTypeBuiltInUltraWideCamera,
			AVCaptureDeviceTypeBuiltInTelephotoCamera,
		];
		AVCaptureDeviceDiscoverySession *session = [AVCaptureDeviceDiscoverySession discoverySessionWithDeviceTypes:types
			mediaType:AVMediaTypeVideo position:AVCaptureDevicePositionUnspecified];
		if (session == nil) {
			self.cameraLabel.text = @"no cameras (AVCaptureDeviceDiscoverySession unavailable)";
			return;
		}
		NSMutableArray<NSString *> *names = [NSMutableArray array];
		for (AVCaptureDevice *device in session.devices) {
			if (device == nil) {
				continue;
			}
			NSString *position = @"?";
			switch (device.position) {
				case AVCaptureDevicePositionBack: position = @"back"; break;
				case AVCaptureDevicePositionFront: position = @"front"; break;
				default: position = @"unspecified"; break;
			}
			[names addObject:[NSString stringWithFormat:@"%@ (%@)", device.localizedName ?: @"?", position]];
		}
		AVAuthorizationStatus status = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo];
		NSString *auth = @"unknown";
		switch (status) {
			case AVAuthorizationStatusAuthorized: auth = @"authorized"; break;
			case AVAuthorizationStatusDenied: auth = @"denied"; break;
			case AVAuthorizationStatusRestricted: auth = @"restricted"; break;
			case AVAuthorizationStatusNotDetermined: auth = @"not determined"; break;
		}
		self.cameraLabel.text = [NSString stringWithFormat:@"%@ · permission %@\n%@",
			names.count ? [NSString stringWithFormat:@"%lu device(s)", (unsigned long)names.count] : @"no cameras",
			auth, names.count ? [names componentsJoinedByString:@"\n"] : @"no capture devices reported by AVFoundation"];
	} @catch (NSException *exception) {
		self.cameraLabel.text = [NSString stringWithFormat:@"camera probe failed: %@\n(the capture service is not present in this rootfs)",
			exception.reason ?: exception.name];
	}
}

- (void)toggleCamera
{
	if (self.session != nil) {
		[self.session stopRunning];
		[self.previewLayer removeFromSuperlayer];
		self.previewLayer = nil;
		self.session = nil;
		[self appendLog:@"camera preview stopped"];
		return;
	}
	[self appendLog:@"camera permission request..."];
	@try {
		[AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL granted) {
			dispatch_async(dispatch_get_main_queue(), ^{
				if (!granted) {
					[self appendLog:@"camera access denied"];
					return;
				}
				[self startCameraPreview];
			});
		}];
	} @catch (NSException *exception) {
		[self appendLog:@"camera request failed: %@", exception.reason ?: exception.name];
	}
}

- (void)startCameraPreview
{
	@try {
		AVCaptureDevice *device = [AVCaptureDevice defaultDeviceWithDeviceType:AVCaptureDeviceTypeBuiltInWideAngleCamera
			mediaType:AVMediaTypeVideo position:AVCaptureDevicePositionBack];
		if (device == nil) {
			[self appendLog:@"no back wide camera"];
			return;
		}
		NSError *error = nil;
		AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:device error:&error];
		if (input == nil) {
			[self appendLog:@"camera input failed: %@", error.localizedDescription ?: @"unknown error"];
			return;
		}
		AVCaptureSession *session = [[AVCaptureSession alloc] init];
		[session beginConfiguration];
		if ([session canSetSessionPreset:AVCaptureSessionPreset1280x720]) {
			session.sessionPreset = AVCaptureSessionPreset1280x720;
		}
		if ([session canAddInput:input]) {
			[session addInput:input];
		}
		[session commitConfiguration];
		self.session = session;
		self.previewLayer = [AVCaptureVideoPreviewLayer layerWithSession:session];
		self.previewLayer.videoGravity = AVLayerVideoGravityResizeAspectFill;
		self.previewLayer.frame = self.previewContainer.bounds;
		[self.previewContainer.layer addSublayer:self.previewLayer];
		dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
			@try {
				[session startRunning];
			} @catch (NSException *exception) {
				[self appendLog:@"camera start failed: %@", exception.reason ?: exception.name];
			}
			dispatch_async(dispatch_get_main_queue(), ^{
				[self appendLog:@"camera preview started: %@", device.localizedName ?: @"?"];
			});
		});
	} @catch (NSException *exception) {
		[self appendLog:@"camera preview failed: %@", exception.reason ?: exception.name];
	}
}

@end

#pragma mark - Tab 5: IPA Installer

/*
 * The rootfs is mounted read-only by default on this port.  The installer
 * needs /Applications writable, so try `mount -u -w /` through every mount
 * binary the rootfs might carry.  Returns YES when a remount command
 * succeeded; `detail` always receives what was tried.
 */
static BOOL S8RemountRootReadWrite(NSString **detail)
{
	static NSArray<NSArray<NSString *> *> *candidates;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		candidates = @[
			@[@"/sbin/mount", @"-u", @"-w", @"/"],
			@[@"/usr/bin/mount", @"-u", @"-w", @"/"],
			@[@"/bin/mount", @"-u", @"-w", @"/"],
			@[@"/usr/sbin/mount", @"-u", @"-w", @"/"],
		];
	});
	NSMutableArray<NSString *> *tried = [NSMutableArray array];
	for (NSArray<NSString *> *args in candidates) {
		if (access(args.firstObject.fileSystemRepresentation, X_OK) != 0) {
			continue;
		}
		int status = S8Run(args);
		[tried addObject:[NSString stringWithFormat:@"%@=%d", args.firstObject, status]];
		if (status == 0) {
			if (detail != NULL) {
				*detail = [tried componentsJoinedByString:@", "];
			}
			return YES;
		}
	}
	if (detail != NULL) {
		*detail = tried.count ? [tried componentsJoinedByString:@", "] : @"mount binary not found";
	}
	return NO;
}

/*
 * Enumerate .ipa files that are already on the device.  There is no
 * UIDocumentPicker in this stripped rootfs, so the Import button offers this
 * list instead of asking a missing extension for a file.
 */
static NSArray<NSString *> *S8IPACandidates(NSString *installDirectory)
{
	NSMutableArray<NSString *> *paths = [NSMutableArray array];
	NSMutableSet<NSString *> *seen = [NSMutableSet set];
	NSMutableArray<NSString *> *directories = [NSMutableArray array];
	if (installDirectory.length != 0) {
		[directories addObject:installDirectory];
	}
	for (NSString *directory in @[@"/var/mobile/Documents/IPA", @"/var/mobile/Documents",
	    @"/var/mobile/Downloads", @"/tmp", NSTemporaryDirectory() ?: @"/tmp"]) {
		if (directory.length != 0 && ![directories containsObject:directory]) {
			[directories addObject:directory];
		}
	}
	NSFileManager *fm = [NSFileManager defaultManager];
	for (NSString *directory in directories) {
		for (NSString *name in [fm contentsOfDirectoryAtPath:directory error:NULL]) {
			if (![name.pathExtension.lowercaseString isEqualToString:@"ipa"]) {
				continue;
			}
			NSString *full = [directory stringByAppendingPathComponent:name];
			BOOL isDirectory = NO;
			if (![fm fileExistsAtPath:full isDirectory:&isDirectory] || isDirectory) {
				continue;
			}
			NSString *key = full.stringByStandardizingPath;
			if ([seen containsObject:key]) {
				continue;
			}
			[seen addObject:key];
			[paths addObject:full];
		}
	}
	[paths sortUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
	return paths;
}

static uint16_t S8Read16(const uint8_t *p)
{
	return (uint16_t)(p[0] | ((uint16_t)p[1] << 8));
}

static uint32_t S8Read32(const uint8_t *p)
{
	return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static void S8SetError(NSError **error, NSString *message)
{
	if (error != NULL) {
		*error = [NSError errorWithDomain:@"S8BenchZip" code:1 userInfo:@{NSLocalizedDescriptionKey: message}];
	}
}

static BOOL S8SafeZipPath(NSString *name)
{
	if (name.length == 0 || [name hasPrefix:@"/"] || [name hasPrefix:@"\\"]) {
		return NO;
	}
	for (NSString *part in [name componentsSeparatedByString:@"/"]) {
		if ([part isEqualToString:@".."]) {
			return NO;
		}
	}
	return YES;
}

static BOOL S8ExtractZip(NSData *data, NSString *destination, NSError **error)
{
	const uint8_t *bytes = (const uint8_t *)data.bytes;
	NSUInteger length = data.length;
	if (length < 22) {
		S8SetError(error, @"file is too small to be a zip");
		return NO;
	}
	NSInteger eocd = -1;
	NSUInteger lowerBound = length > (22 + 65535) ? length - 22 - 65535 : 0;
	for (NSInteger i = (NSInteger)length - 22; i >= (NSInteger)lowerBound; i--) {
		if (S8Read32(bytes + i) == 0x06054b50u) {
			eocd = i;
			break;
		}
	}
	if (eocd < 0) {
		S8SetError(error, @"zip end-of-central-directory not found");
		return NO;
	}
	uint16_t entries = S8Read16(bytes + eocd + 10);
	uint32_t centralOffset = S8Read32(bytes + eocd + 16);
	if ((NSUInteger)centralOffset + 46 > length) {
		S8SetError(error, @"bad central directory offset");
		return NO;
	}

	NSFileManager *fm = [NSFileManager defaultManager];
	NSError *createError = nil;
	if (![fm createDirectoryAtPath:destination withIntermediateDirectories:YES attributes:nil error:&createError]) {
		S8SetError(error, [NSString stringWithFormat:@"cannot create %@: %@", destination, createError.localizedDescription]);
		return NO;
	}

	NSUInteger offset = centralOffset;
	for (uint16_t i = 0; i < entries; i++) {
		if (offset + 46 > length || S8Read32(bytes + offset) != 0x02014b50u) {
			S8SetError(error, [NSString stringWithFormat:@"bad central entry %u", i]);
			return NO;
		}
		uint16_t method = S8Read16(bytes + offset + 10);
		uint32_t compressedSize = S8Read32(bytes + offset + 20);
		uint32_t uncompressedSize = S8Read32(bytes + offset + 24);
		uint16_t nameLength = S8Read16(bytes + offset + 28);
		uint16_t extraLength = S8Read16(bytes + offset + 30);
		uint16_t commentLength = S8Read16(bytes + offset + 32);
		uint32_t localOffset = S8Read32(bytes + offset + 42);
		if (offset + 46 + nameLength + extraLength + commentLength > length) {
			S8SetError(error, [NSString stringWithFormat:@"truncated central entry %u", i]);
			return NO;
		}
		NSString *name = [[NSString alloc] initWithBytes:bytes + offset + 46 length:nameLength encoding:NSUTF8StringEncoding];
		if (name == nil) {
			name = [[NSString alloc] initWithBytes:bytes + offset + 46 length:nameLength encoding:NSISOLatin1StringEncoding];
		}
		if (name == nil || !S8SafeZipPath(name)) {
			S8SetError(error, [NSString stringWithFormat:@"unsafe zip entry %@", name ?: @"?"]);
			return NO;
		}
		offset += 46 + nameLength + extraLength + commentLength;

		NSString *target = [destination stringByAppendingPathComponent:name];
		BOOL isDirectory = [name hasSuffix:@"/"];
		if (isDirectory) {
			[fm createDirectoryAtPath:target withIntermediateDirectories:YES attributes:nil error:NULL];
			continue;
		}
		NSString *parent = [target stringByDeletingLastPathComponent];
		[fm createDirectoryAtPath:parent withIntermediateDirectories:YES attributes:nil error:NULL];

		if ((NSUInteger)localOffset + 30 > length || S8Read32(bytes + localOffset) != 0x04034b50u) {
			S8SetError(error, [NSString stringWithFormat:@"bad local header for %@", name]);
			return NO;
		}
		uint16_t localNameLength = S8Read16(bytes + localOffset + 26);
		uint16_t localExtraLength = S8Read16(bytes + localOffset + 28);
		NSUInteger dataOffset = (NSUInteger)localOffset + 30 + localNameLength + localExtraLength;
		if (dataOffset + compressedSize > length) {
			S8SetError(error, [NSString stringWithFormat:@"truncated data for %@", name]);
			return NO;
		}

		if (method == 0) {
			NSData *payload = [data subdataWithRange:NSMakeRange(dataOffset, compressedSize)];
			if (![payload writeToFile:target options:NSDataWritingAtomic error:&createError]) {
				S8SetError(error, [NSString stringWithFormat:@"write %@: %@", name, createError.localizedDescription]);
				return NO;
			}
		} else if (method == 8) {
			NSMutableData *output = [NSMutableData dataWithLength:uncompressedSize ?: 1];
			z_stream stream;
			memset(&stream, 0, sizeof(stream));
			stream.next_in = (Bytef *)(bytes + dataOffset);
			stream.avail_in = compressedSize;
			stream.next_out = (Bytef *)output.mutableBytes;
			stream.avail_out = (uInt)output.length;
			if (inflateInit2(&stream, -MAX_WBITS) != Z_OK) {
				S8SetError(error, [NSString stringWithFormat:@"inflate init failed for %@", name]);
				return NO;
			}
			int result = inflate(&stream, Z_FINISH);
			inflateEnd(&stream);
			if (result != Z_STREAM_END) {
				S8SetError(error, [NSString stringWithFormat:@"inflate failed for %@ (%d)", name, result]);
				return NO;
			}
			[output setLength:stream.total_out];
			if (![output writeToFile:target options:NSDataWritingAtomic error:&createError]) {
				S8SetError(error, [NSString stringWithFormat:@"write %@: %@", name, createError.localizedDescription]);
				return NO;
			}
		} else {
			S8SetError(error, [NSString stringWithFormat:@"unsupported zip method %u for %@", method, name]);
			return NO;
		}
	}
	return YES;
}

static BOOL S8RegisterBundle(NSString *path)
{
	Class workspaceClass = objc_getClass("LSApplicationWorkspace");
	if (workspaceClass == Nil) {
		dlopen("/System/Library/PrivateFrameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_NOW);
		workspaceClass = objc_getClass("LSApplicationWorkspace");
	}
	if (workspaceClass == Nil) {
		dlopen("/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_NOW);
		workspaceClass = objc_getClass("LSApplicationWorkspace");
	}
	if (workspaceClass == Nil) {
		return NO;
	}
	SEL defaultSelector = sel_registerName("defaultWorkspace");
	id workspace = ((id (*)(id, SEL))objc_msgSend)(workspaceClass, defaultSelector);
	if (workspace == nil) {
		return NO;
	}
	NSURL *url = [NSURL fileURLWithPath:path];
	SEL registerSelector = sel_registerName("registerApplicationBundle:");
	return ((BOOL (*)(id, SEL, id))objc_msgSend)(workspace, registerSelector, url);
}

@interface IPAInstallerViewController : UIViewController <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UITextView *logView;
@property (nonatomic, strong) UILabel *pathLabel;
@property (nonatomic, strong) NSString *ipaDirectory;
@property (nonatomic, strong) NSArray<NSString *> *ipaFiles;
@property (nonatomic, assign) BOOL installing;
@end

@implementation IPAInstallerViewController

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = @"IPA Installer";
	self.view.backgroundColor = S8Background();
	self.ipaFiles = @[];

	NSString *preferred = @"/var/mobile/Documents/IPA";
	NSFileManager *fm = [NSFileManager defaultManager];
	if (![fm fileExistsAtPath:preferred]) {
		[fm createDirectoryAtPath:preferred withIntermediateDirectories:YES attributes:nil error:NULL];
	}
	if ([fm isWritableFileAtPath:preferred]) {
		self.ipaDirectory = preferred;
	} else {
		NSString *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject ?: NSTemporaryDirectory();
		self.ipaDirectory = [documents stringByAppendingPathComponent:@"IPA"];
		[fm createDirectoryAtPath:self.ipaDirectory withIntermediateDirectories:YES attributes:nil error:NULL];
	}

	self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Import"
		style:UIBarButtonItemStylePlain target:self action:@selector(importTapped)];

	self.pathLabel = S8Label([NSString stringWithFormat:@"Folder: %@", self.ipaDirectory], 11.0f, UIFontWeightRegular, [UIColor secondaryLabelColor]);
	self.pathLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
	self.pathLabel.translatesAutoresizingMaskIntoConstraints = NO;
	[self.view addSubview:self.pathLabel];

	self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
	self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
	self.tableView.backgroundColor = [UIColor clearColor];
	self.tableView.separatorColor = [UIColor colorWithWhite:1.0 alpha:0.08];
	self.tableView.dataSource = self;
	self.tableView.delegate = self;
	self.tableView.rowHeight = 54.0f;
	[self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"ipa"];
	[self.view addSubview:self.tableView];

	self.logView = [[UITextView alloc] initWithFrame:CGRectZero];
	self.logView.translatesAutoresizingMaskIntoConstraints = NO;
	self.logView.backgroundColor = [UIColor blackColor];
	self.logView.textColor = [UIColor colorWithRed:0.45f green:0.95f blue:0.55f alpha:1.0f];
	self.logView.font = [UIFont monospacedSystemFontOfSize:10.5f weight:UIFontWeightRegular];
	self.logView.editable = NO;
	self.logView.textContainerInset = UIEdgeInsetsMake(8, 8, 8, 8);
	self.logView.layer.cornerRadius = 10.0f;
	[self.view addSubview:self.logView];

	UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
	[NSLayoutConstraint activateConstraints:@[
		[self.pathLabel.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8.0f],
		[self.pathLabel.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16.0f],
		[self.pathLabel.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16.0f],
		[self.tableView.topAnchor constraintEqualToAnchor:self.pathLabel.bottomAnchor constant:8.0f],
		[self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
		[self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
		[self.tableView.bottomAnchor constraintEqualToAnchor:self.logView.topAnchor constant:-8.0f],
		[self.logView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16.0f],
		[self.logView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16.0f],
		[self.logView.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8.0f],
		[self.logView.heightAnchor constraintEqualToConstant:190.0f],
	]];

	[self appendLog:@"IPA installer ready v2"];
	[self appendLog:@"install folder: %@", self.ipaDirectory];
	[self appendLog:@"rootfs /Applications writability: %@ (Import/install remounts / rw)",
		[[NSFileManager defaultManager] isWritableFileAtPath:@"/Applications"] ? @"yes" : @"no"];
	[self refreshList];
}

- (void)viewWillAppear:(BOOL)animated
{
	[super viewWillAppear:animated];
	[self refreshList];
}

- (void)appendLog:(NSString *)format, ...
{
	va_list args;
	va_start(args, format);
	NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
	va_end(args);
	NSString *line = [NSString stringWithFormat:@"[%@] %@\n",
		[NSDateFormatter localizedStringFromDate:[NSDate date] dateStyle:NSDateFormatterNoStyle timeStyle:NSDateFormatterMediumStyle], message];
	dispatch_async(dispatch_get_main_queue(), ^{
		self.logView.text = [self.logView.text stringByAppendingString:line];
		[self.logView scrollRangeToVisible:NSMakeRange(self.logView.text.length, 0)];
	});
	NSLog(@"S8Bench IPA: %@", message);
}

- (void)refreshList
{
	NSArray<NSString *> *all = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:self.ipaDirectory error:NULL];
	NSMutableArray<NSString *> *ipas = [NSMutableArray array];
	for (NSString *name in all) {
		if ([name.pathExtension.lowercaseString isEqualToString:@"ipa"]) {
			[ipas addObject:name];
		}
	}
	[ipas sortUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
	self.ipaFiles = ipas;
	[self.tableView reloadData];
}

- (void)importTapped
{
	NSArray<NSString *> *candidates = S8IPACandidates(self.ipaDirectory);
	if (candidates.count == 0) {
		UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"No IPA files found"
			message:@"Copy .ipa files into /var/mobile/Documents/IPA/ or /tmp/ (Filza, scp, or the helper VM), then tap Import again."
			preferredStyle:UIAlertControllerStyleAlert];
		[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
		[self presentViewController:alert animated:YES completion:nil];
		return;
	}

	NSFileManager *fm = [NSFileManager defaultManager];
	UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Import IPA"
		message:@"Files already on this device"
		preferredStyle:UIAlertControllerStyleActionSheet];
	for (NSString *path in candidates) {
		NSDictionary *attributes = [fm attributesOfItemAtPath:path error:NULL];
		double megabytes = [attributes[NSFileSize] unsignedLongLongValue] / 1048576.0;
		NSString *title = [NSString stringWithFormat:@"%@ · %.1f MB", path.lastPathComponent, megabytes];
		[sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault
			handler:^(UIAlertAction *action) {
				(void)action;
				[self importFile:path];
			}]];
	}
	[sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
	sheet.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
	[self presentViewController:sheet animated:YES completion:nil];
}

- (void)importFile:(NSString *)path
{
	NSFileManager *fm = [NSFileManager defaultManager];
	NSString *name = path.lastPathComponent;
	NSString *destination = [self.ipaDirectory stringByAppendingPathComponent:name];
	if ([[path stringByStandardizingPath] isEqualToString:[destination stringByStandardizingPath]]) {
		[self appendLog:@"%@ is already in the install folder", name];
	} else {
		NSError *error = nil;
		[fm removeItemAtPath:destination error:NULL];
		if ([fm copyItemAtPath:path toPath:destination error:&error]) {
			NSDictionary *attributes = [fm attributesOfItemAtPath:destination error:NULL];
			[self appendLog:@"imported %@ (%llu bytes)", name,
				(unsigned long long)[attributes[NSFileSize] unsignedLongLongValue]];
		} else {
			[self appendLog:@"import failed: %@", error.localizedDescription ?: @"unknown error"];
		}
	}
	[self refreshList];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	(void)tableView;
	(void)section;
	return (NSInteger)self.ipaFiles.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ipa" forIndexPath:indexPath];
	NSString *name = self.ipaFiles[(NSUInteger)indexPath.row];
	cell.backgroundColor = S8CardColor();
	cell.textLabel.text = name;
	cell.textLabel.textColor = [UIColor labelColor];
	cell.textLabel.font = [UIFont systemFontOfSize:14.0f weight:UIFontWeightMedium];
	cell.detailTextLabel.text = @"tap to install";
	cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
	cell.textLabel.numberOfLines = 1;
	cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	if (self.installing) {
		[self appendLog:@"install already running"];
		return;
	}
	NSString *name = self.ipaFiles[(NSUInteger)indexPath.row];
	[self installIPA:[self.ipaDirectory stringByAppendingPathComponent:name]];
}

- (void)installIPA:(NSString *)path
{
	self.installing = YES;
	[self appendLog:@"installing %@", path.lastPathComponent];
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		@try {
			NSFileManager *fm = [NSFileManager defaultManager];
			NSData *data = [NSData dataWithContentsOfFile:path options:0 error:NULL];
			if (data == nil) {
				[self appendLog:@"cannot read IPA"];
				return;
			}
			NSString *temporary = [NSTemporaryDirectory() stringByAppendingPathComponent:
				[@"s8bench-" stringByAppendingString:NSUUID.UUID.UUIDString]];
			NSError *error = nil;
			if (!S8ExtractZip(data, temporary, &error)) {
				[self appendLog:@"unzip failed: %@", error.localizedDescription ?: @"unknown error"];
				return;
			}
			NSString *payload = [temporary stringByAppendingPathComponent:@"Payload"];
			NSString *appName = nil;
			for (NSString *item in [fm contentsOfDirectoryAtPath:payload error:NULL]) {
				if ([item.pathExtension.lowercaseString isEqualToString:@"app"]) {
					appName = item;
					break;
				}
			}
			if (appName == nil) {
				for (NSString *item in [fm contentsOfDirectoryAtPath:temporary error:NULL]) {
					if ([item.pathExtension.lowercaseString isEqualToString:@"app"]) {
						appName = item;
						break;
					}
				}
			}
			if (appName == nil) {
				[self appendLog:@"no .app inside Payload/"];
				return;
			}
			NSString *source = [[temporary stringByAppendingPathComponent:@"Payload"] stringByAppendingPathComponent:appName];
			if (![fm fileExistsAtPath:source]) {
				source = [temporary stringByAppendingPathComponent:appName];
			}
			NSString *mountDetail = nil;
			BOOL remounted = S8RemountRootReadWrite(&mountDetail);
			BOOL writable = [fm isWritableFileAtPath:@"/Applications"];
			[self appendLog:@"remount / rw: %@ (%@), /Applications writable: %@",
				remounted ? @"ok" : @"failed", mountDetail ?: @"?", writable ? @"yes" : @"no"];
			NSString *destination = [@"/Applications" stringByAppendingPathComponent:appName];
			[fm removeItemAtPath:destination error:NULL];
			if (![fm copyItemAtPath:source toPath:destination error:&error]) {
				[self appendLog:@"copy to /Applications failed: %@", error.localizedDescription ?: @"unknown error"];
				return;
			}
			NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:
				[destination stringByAppendingPathComponent:@"Info.plist"]];
			NSString *executable = info[@"CFBundleExecutable"];
			if (executable.length != 0) {
				NSString *executablePath = [destination stringByAppendingPathComponent:executable];
				if (chmod(executablePath.fileSystemRepresentation, 0755) != 0) {
					[self appendLog:@"chmod failed: %s", strerror(errno)];
				} else {
					[self appendLog:@"chmod 0755 %@", executable];
				}
			}
			int sign = S8Run(@[@"/usr/bin/codesign", @"-f", @"-s", @"-", destination]);
			[self appendLog:@"codesign ad-hoc: status %d", sign];
			BOOL registered = S8RegisterBundle(destination);
			[self appendLog:@"LSApplicationWorkspace registration: %@", registered ? @"ok" : @"unavailable"];
			NSArray<NSString *> *uicachePaths = @[@"/usr/bin/uicache", @"/usr/local/bin/uicache", @"/usr/bin/uicache7"];
			BOOL ran = NO;
			for (NSString *candidate in uicachePaths) {
				if (access(candidate.fileSystemRepresentation, X_OK) == 0) {
					int status = S8Run(@[candidate, @"-a"]);
					[self appendLog:@"%@ -a: status %d", candidate, status];
					ran = YES;
					break;
				}
			}
			if (!ran) {
				[self appendLog:@"uicache not found; icon may appear after a respring"];
			}
			[fm removeItemAtPath:temporary error:NULL];
			[self appendLog:@"installed %@", destination];
		} @catch (NSException *exception) {
			[self appendLog:@"install failed: %@", exception.reason ?: exception.name];
		} @finally {
			self.installing = NO;
		}
	});
}

@end

#pragma mark - App delegate

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
	(void)application;
	(void)launchOptions;
	self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
	self.window.backgroundColor = S8Background();
	self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;

	UITabBarController *tabs = [[UITabBarController alloc] init];
	tabs.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;

	UIViewController *system = [[UINavigationController alloc] initWithRootViewController:[[SystemViewController alloc] init]];
	system.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"System" image:[UIImage systemImageNamed:@"cpu"] tag:0];
	system.title = @"System";

	UIViewController *render = [[UINavigationController alloc] initWithRootViewController:[[RenderViewController alloc] init]];
	render.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"UI & Render" image:[UIImage systemImageNamed:@"paintbrush.fill"] tag:1];
	render.title = @"UI & Render";

	UIViewController *touch = [[UINavigationController alloc] initWithRootViewController:[[TouchMetalViewController alloc] init]];
	touch.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Touch & Metal" image:[UIImage systemImageNamed:@"hand.draw.fill"] tag:2];
	touch.title = @"Touch & Metal";

	UIViewController *hardware = [[UINavigationController alloc] initWithRootViewController:[[HardwareViewController alloc] init]];
	hardware.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Hardware & I/O" image:[UIImage systemImageNamed:@"bolt.horizontal.fill"] tag:3];
	hardware.title = @"Hardware & I/O";

	UIViewController *installer = [[UINavigationController alloc] initWithRootViewController:[[IPAInstallerViewController alloc] init]];
	installer.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"IPA Installer" image:[UIImage systemImageNamed:@"square.and.arrow.down.fill"] tag:4];
	installer.title = @"IPA Installer";

	tabs.viewControllers = @[system, render, touch, hardware, installer];

	/*
	 * The S8+ panel is rounded at the bottom corners.  With five tabs the
	 * outer titles sit close enough to the curve that "System" was clipped
	 * on the real device, so pull the first and last item inward by 6 pt
	 * (icon and title together, to keep them centred on each other).
	 */
	system.tabBarItem.titlePositionAdjustment = UIOffsetMake(6.0f, 0.0f);
	system.tabBarItem.imageInsets = UIEdgeInsetsMake(0.0f, 6.0f, 0.0f, -6.0f);
	installer.tabBarItem.titlePositionAdjustment = UIOffsetMake(-6.0f, 0.0f);
	installer.tabBarItem.imageInsets = UIEdgeInsetsMake(0.0f, -6.0f, 0.0f, 6.0f);

	UITabBarAppearance *appearance = [[UITabBarAppearance alloc] init];
	[appearance configureWithOpaqueBackground];
	appearance.backgroundColor = [UIColor colorWithRed:0.055f green:0.065f blue:0.085f alpha:1.0f];
	appearance.stackedLayoutAppearance.normal.iconColor = [UIColor secondaryLabelColor];
	appearance.stackedLayoutAppearance.normal.titleTextAttributes = @{NSForegroundColorAttributeName: [UIColor secondaryLabelColor]};
	appearance.stackedLayoutAppearance.selected.iconColor = [UIColor colorWithRed:0.24f green:0.82f blue:0.88f alpha:1.0f];
	appearance.stackedLayoutAppearance.selected.titleTextAttributes = @{NSForegroundColorAttributeName: [UIColor colorWithRed:0.24f green:0.82f blue:0.88f alpha:1.0f]};
	tabs.tabBar.standardAppearance = appearance;
	tabs.tabBar.scrollEdgeAppearance = appearance;

	self.window.rootViewController = tabs;
	[self.window makeKeyAndVisible];
	return YES;
}

@end

int main(int argc, char *argv[])
{
	@autoreleasepool {
		return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
	}
}
