// S8Games: four small UIKit games for the dream2lte iOS 16 bring-up:
// 2048, Tetris, Flappy and Snake. Everything is drawn with CoreGraphics so it
// stays readable at the ~5 FPS the current framebuffer delivers.
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <stdlib.h>
#import <string.h>

static UIColor *RGBA(CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
	return [UIColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:a];
}
static UIColor *RGB(CGFloat r, CGFloat g, CGFloat b) { return RGBA(r, g, b, 1.0); }

static UILabel *MakeLabel(NSString *text, CGFloat size, UIColor *color) {
	UILabel *l = [[UILabel alloc] init];
	l.text = text;
	l.font = [UIFont systemFontOfSize:size weight:UIFontWeightBold];
	l.textColor = color;
	l.textAlignment = NSTextAlignmentCenter;
	return l;
}

static UIButton *MakeButton(NSString *title, UIColor *bg, id target, SEL action) {
	UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
	[b setTitle:title forState:UIControlStateNormal];
	[b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
	b.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
	b.backgroundColor = bg;
	b.layer.cornerRadius = 8;
	b.layer.cornerCurve = kCACornerCurveContinuous;
	[b addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
	return b;
}

#pragma mark - 2048

@interface G2048VC : UIViewController
@property (nonatomic, strong) UILabel *scoreLabel;
@property (nonatomic, strong) UIView *grid;
@property (nonatomic, strong) NSMutableArray<UILabel *> *tiles;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *cells;
@property (nonatomic) NSInteger score;
@property (nonatomic) BOOL won;
@end

@implementation G2048VC

- (void)viewDidLoad {
	[super viewDidLoad];
	self.title = @"2048";
	self.view.backgroundColor = RGB(250, 248, 239);
	self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"New" style:UIBarButtonItemStylePlain target:self action:@selector(newGame)];
	self.cells = [NSMutableArray arrayWithCapacity:16];
	self.tiles = [NSMutableArray arrayWithCapacity:16];
	for (int i = 0; i < 16; i++) [self.cells addObject:@0];

	self.scoreLabel = MakeLabel(@"0", 18, RGB(119, 110, 101));
	self.grid = [[UIView alloc] init];
	self.grid.backgroundColor = RGB(187, 173, 160);
	self.grid.layer.cornerRadius = 8;
	[self.view addSubview:self.grid];
	[self.view addSubview:self.scoreLabel];

	for (int i = 0; i < 16; i++) {
		UILabel *t = MakeLabel(@"", 26, RGB(119, 110, 101));
		t.backgroundColor = RGB(205, 193, 180);
		t.layer.cornerCurve = kCACornerCurveContinuous;
		t.clipsToBounds = YES;
		t.adjustsFontSizeToFitWidth = YES;
		t.minimumScaleFactor = 0.4;
		[self.grid addSubview:t];
		[self.tiles addObject:t];
	}

	for (int d = 0; d < 4; d++) {
		UISwipeGestureRecognizer *g = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swiped:)];
		g.direction = (UISwipeGestureRecognizerDirection)(1 << d);
		[self.view addGestureRecognizer:g];
	}
	[self newGame];
}

- (void)viewDidLayoutSubviews {
	[super viewDidLayoutSubviews];
	CGRect safe = self.view.safeAreaLayoutGuide.layoutFrame;
	CGFloat top = CGRectGetMinY(safe) + 8;
	CGFloat size = MIN(CGRectGetWidth(safe) - 24, CGRectGetHeight(safe) - 90);
	self.scoreLabel.frame = CGRectMake(CGRectGetMaxX(safe) - 100, top, 90, 34);
	self.grid.frame = CGRectMake(CGRectGetMidX(safe) - size / 2, top + 48, size, size);
	CGFloat padding = 8;
	CGFloat tile = (size - padding * 5) / 4;
	for (int i = 0; i < 16; i++) {
		int r = i / 4, c = i % 4;
		self.tiles[i].frame = CGRectMake(padding + c * (tile + padding),
										 padding + r * (tile + padding), tile, tile);
		self.tiles[i].layer.cornerRadius = MAX(4, tile * 0.08);
	}
}

- (void)newGame {
	for (int i = 0; i < 16; i++) self.cells[i] = @0;
	self.score = 0;
	self.won = NO;
	[self addRandom];
	[self addRandom];
	[self refresh];
}

- (void)addRandom {
	NSMutableArray *empty = [NSMutableArray array];
	for (int i = 0; i < 16; i++) if (self.cells[i].intValue == 0) [empty addObject:@(i)];
	if (empty.count == 0) return;
	int idx = [empty[arc4random_uniform((uint32_t)empty.count)] intValue];
	self.cells[idx] = (arc4random_uniform(10) == 0) ? @4 : @2;
}

- (UIColor *)colorFor:(int)v {
	switch (v) {
		case 0: return RGB(205, 193, 180);
		case 2: return RGB(238, 228, 218);
		case 4: return RGB(237, 224, 200);
		case 8: return RGB(242, 177, 121);
		case 16: return RGB(245, 149, 99);
		case 32: return RGB(246, 124, 95);
		case 64: return RGB(246, 94, 59);
		case 128: return RGB(237, 207, 114);
		case 256: return RGB(237, 204, 97);
		case 512: return RGB(237, 200, 80);
		case 1024: return RGB(237, 197, 63);
		default: return RGB(237, 194, 46);
	}
}

- (void)refresh {
	for (int i = 0; i < 16; i++) {
		int v = self.cells[i].intValue;
		UILabel *t = self.tiles[i];
		t.text = v ? [NSString stringWithFormat:@"%d", v] : @"";
		t.backgroundColor = [self colorFor:v];
		t.textColor = v <= 4 ? RGB(119, 110, 101) : [UIColor whiteColor];
		t.font = [UIFont systemFontOfSize:(v >= 1024 ? 20 : (v >= 128 ? 24 : 28)) weight:UIFontWeightBold];
	}
	self.scoreLabel.text = [NSString stringWithFormat:@"%ld", (long)self.score];
}

- (void)swiped:(UISwipeGestureRecognizer *)g {
	int dir = 0;
	if (g.direction == UISwipeGestureRecognizerDirectionRight) dir = 1;
	else if (g.direction == UISwipeGestureRecognizerDirectionUp) dir = 2;
	else if (g.direction == UISwipeGestureRecognizerDirectionDown) dir = 3;
	[self slide:dir];
}

- (BOOL)slide:(int)dir {
	BOOL changed = NO;
	for (int i = 0; i < 4; i++) {
		NSMutableArray *vals = [NSMutableArray array];
		for (int j = 0; j < 4; j++) {
			int r, c;
			if (dir == 0) { r = i; c = j; }
			else if (dir == 1) { r = i; c = 3 - j; }
			else if (dir == 2) { r = j; c = i; }
			else { r = 3 - j; c = i; }
			NSNumber *n = self.cells[r * 4 + c];
			if (n.intValue) [vals addObject:n];
		}
		NSMutableArray *out = [NSMutableArray array];
		for (NSUInteger k = 0; k < vals.count; k++) {
			if (k + 1 < vals.count && [vals[k] intValue] == [vals[k + 1] intValue]) {
				int v = [vals[k] intValue] * 2;
				[out addObject:@(v)];
				self.score += v;
				if (v == 2048 && !self.won) {
					self.won = YES;
					UIAlertController *a = [UIAlertController alertControllerWithTitle:@"2048!" message:@"You win. Keep going?" preferredStyle:UIAlertControllerStyleAlert];
					[a addAction:[UIAlertAction actionWithTitle:@"Continue" style:UIAlertActionStyleDefault handler:nil]];
					[self presentViewController:a animated:YES completion:nil];
				}
				k++;
			} else {
				[out addObject:vals[k]];
			}
		}
		while (out.count < 4) [out addObject:@0];
		for (int j = 0; j < 4; j++) {
			int r, c;
			if (dir == 0) { r = i; c = j; }
			else if (dir == 1) { r = i; c = 3 - j; }
			else if (dir == 2) { r = j; c = i; }
			else { r = 3 - j; c = i; }
			if (![self.cells[r * 4 + c] isEqual:out[j]]) {
				self.cells[r * 4 + c] = out[j];
				changed = YES;
			}
		}
	}
	if (changed) {
		[self addRandom];
		[self refresh];
		[self checkGameOver];
	}
	return changed;
}

- (void)checkGameOver {
	for (int i = 0; i < 16; i++) if (self.cells[i].intValue == 0) return;
	for (int r = 0; r < 4; r++) {
		for (int c = 0; c < 4; c++) {
			int v = self.cells[r * 4 + c].intValue;
			if (c < 3 && self.cells[r * 4 + c + 1].intValue == v) return;
			if (r < 3 && self.cells[(r + 1) * 4 + c].intValue == v) return;
		}
	}
	UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Game over" message:[NSString stringWithFormat:@"Score %ld", (long)self.score] preferredStyle:UIAlertControllerStyleAlert];
	[a addAction:[UIAlertAction actionWithTitle:@"New game" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self newGame]; }]];
	[self presentViewController:a animated:YES completion:nil];
}

@end

#pragma mark - Tetris

static const int kTetrominoes[7][16] = {
	{0,0,0,0, 1,1,1,1, 0,0,0,0, 0,0,0,0}, // I
	{0,0,0,0, 0,1,1,0, 0,1,1,0, 0,0,0,0}, // O
	{0,0,0,0, 0,1,0,0, 1,1,1,0, 0,0,0,0}, // T
	{0,0,0,0, 0,1,1,0, 1,1,0,0, 0,0,0,0}, // S
	{0,0,0,0, 1,1,0,0, 0,1,1,0, 0,0,0,0}, // Z
	{0,0,0,0, 1,0,0,0, 1,1,1,0, 0,0,0,0}, // J
	{0,0,0,0, 0,0,1,0, 1,1,1,0, 0,0,0,0}, // L
};

static UIColor *TetrisColor(int v) {
	static UIColor *colors[8];
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		colors[0] = RGB(24, 24, 32);
		colors[1] = RGB(80, 190, 220);
		colors[2] = RGB(240, 200, 70);
		colors[3] = RGB(180, 110, 220);
		colors[4] = RGB(90, 210, 120);
		colors[5] = RGB(230, 80, 90);
		colors[6] = RGB(90, 130, 240);
		colors[7] = RGB(240, 150, 60);
	});
	return colors[v & 7];
}

@interface TetrisBoard : UIView
@property (nonatomic, strong) NSMutableArray<NSNumber *> *cells;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *active;
@end
@implementation TetrisBoard
- (void)drawRect:(CGRect)rect {
	CGContextRef ctx = UIGraphicsGetCurrentContext();
	CGContextSetFillColorWithColor(ctx, RGB(18, 18, 24).CGColor);
	CGContextFillRect(ctx, self.bounds);
	CGFloat cw = CGRectGetWidth(self.bounds) / 10.0;
	CGFloat ch = CGRectGetHeight(self.bounds) / 20.0;
	for (int y = 0; y < 20; y++) {
		for (int x = 0; x < 10; x++) {
			int v = self.active[y * 10 + x].intValue;
			if (!v) v = self.cells[y * 10 + x].intValue;
			CGRect r = CGRectMake(x * cw + 1, y * ch + 1, cw - 2, ch - 2);
			if (v) {
				CGContextSetFillColorWithColor(ctx, TetrisColor(v).CGColor);
				CGContextFillRect(ctx, r);
			} else if ((x + y) & 1) {
				CGContextSetFillColorWithColor(ctx, RGBA(255, 255, 255, 0.03).CGColor);
				CGContextFillRect(ctx, r);
			}
		}
	}
}
@end

@interface TetrisVC : UIViewController
@property (nonatomic, strong) TetrisBoard *board;
@property (nonatomic, strong) UILabel *scoreLabel;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, strong) NSMutableArray<UIButton *> *buttons;
@property (nonatomic) int pieceColor;
@property (nonatomic) int pieceX, pieceY;
@property (nonatomic) NSInteger score;
@property (nonatomic) NSInteger lines;
@property (nonatomic) BOOL over;
@end

@implementation TetrisVC {
	int _piece[16];
}

- (void)viewDidLoad {
	[super viewDidLoad];
	self.title = @"Tetris";
	self.view.backgroundColor = RGB(28, 28, 38);
	self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"New" style:UIBarButtonItemStylePlain target:self action:@selector(newGame)];
	self.board = [[TetrisBoard alloc] init];
	self.board.cells = [NSMutableArray arrayWithCapacity:200];
	self.board.active = [NSMutableArray arrayWithCapacity:200];
	for (int i = 0; i < 200; i++) { [self.board.cells addObject:@0]; [self.board.active addObject:@0]; }
	self.board.backgroundColor = RGB(18, 18, 24);
	self.board.layer.cornerRadius = 6;
	self.board.clipsToBounds = YES;
	[self.view addSubview:self.board];

	self.scoreLabel = MakeLabel(@"", 16, [UIColor whiteColor]);
	self.statusLabel = MakeLabel(@"", 15, RGB(240, 200, 70));
	[self.view addSubview:self.scoreLabel];
	[self.view addSubview:self.statusLabel];

	self.buttons = [NSMutableArray array];
	NSArray *titles = @[@"◀", @"▶", @"⟳", @"▼", @"⤓"];
	NSArray *sels = @[@"goLeft", @"goRight", @"rotate", @"goDown", @"hardDrop"];
	for (int i = 0; i < (int)titles.count; i++) {
		UIButton *b = MakeButton(titles[i], RGB(60, 60, 82), self, NSSelectorFromString(sels[i]));
		[self.view addSubview:b];
		[self.buttons addObject:b];
	}
	[self newGame];
}

- (void)viewWillDisappear:(BOOL)animated {
	[super viewWillDisappear:animated];
	[self.timer invalidate];
	self.timer = nil;
}

- (void)viewDidLayoutSubviews {
	[super viewDidLayoutSubviews];
	CGRect safe = self.view.safeAreaLayoutGuide.layoutFrame;
	CGFloat top = CGRectGetMinY(safe) + 4;
	CGFloat labelH = 28;
	self.scoreLabel.frame = CGRectMake(CGRectGetMinX(safe) + 8, top, 160, labelH);
	self.statusLabel.frame = CGRectMake(CGRectGetMaxX(safe) - 148, top, 140, labelH);
	CGFloat avail = CGRectGetHeight(safe) - labelH - 86;
	CGFloat bw = MIN(CGRectGetWidth(safe) - 24, avail / 2.0);
	CGFloat bh = bw * 2.0;
	self.board.frame = CGRectMake(CGRectGetMidX(safe) - bw / 2, top + labelH + 4, bw, bh);
	CGFloat y = CGRectGetMaxY(self.board.frame) + 10;
	CGFloat gap = 6, total = CGRectGetWidth(safe) - 24;
	CGFloat w = (total - gap * 4) / 5.0;
	for (int i = 0; i < 5; i++) self.buttons[i].frame = CGRectMake(12 + i * (w + gap), y, w, 44);
}

- (void)newGame {
	[self.timer invalidate];
	self.timer = nil;
	for (int i = 0; i < 200; i++) { self.board.cells[i] = @0; self.board.active[i] = @0; }
	self.score = 0;
	self.lines = 0;
	self.over = NO;
	self.statusLabel.text = @"";
	[self spawn];
	[self.board setNeedsDisplay];
	[self updateScore];
	self.timer = [NSTimer scheduledTimerWithTimeInterval:0.65 target:self selector:@selector(tick) userInfo:nil repeats:YES];
}

- (void)updateScore {
	self.scoreLabel.text = [NSString stringWithFormat:@"%ld pts  %ld lines", (long)self.score, (long)self.lines];
}

- (void)spawn {
	int type = arc4random_uniform(7);
	memcpy(_piece, kTetrominoes[type], sizeof(_piece));
	_pieceColor = type + 1;
	_pieceX = 3;
	_pieceY = 0;
	if ([self collidesX:_pieceX y:_pieceY]) {
		self.over = YES;
		self.statusLabel.text = @"GAME OVER";
		[self.timer invalidate];
		self.timer = nil;
	}
	[self syncActive];
}

- (void)syncActive {
	for (int i = 0; i < 200; i++) self.board.active[i] = @0;
	for (int y = 0; y < 4; y++) {
		for (int x = 0; x < 4; x++) {
			if (!_piece[y * 4 + x]) continue;
			int bx = _pieceX + x, by = _pieceY + y;
			if (by >= 0 && by < 20 && bx >= 0 && bx < 10) self.board.active[by * 10 + bx] = @(_pieceColor);
		}
	}
	[self.board setNeedsDisplay];
}

- (BOOL)collidesX:(int)px y:(int)py {
	for (int y = 0; y < 4; y++) {
		for (int x = 0; x < 4; x++) {
			if (!_piece[y * 4 + x]) continue;
			int bx = px + x, by = py + y;
			if (bx < 0 || bx >= 10 || by >= 20) return YES;
			if (by >= 0 && self.board.cells[by * 10 + bx].intValue) return YES;
		}
	}
	return NO;
}

- (void)tick {
	if (self.over) return;
	if (![self collidesX:_pieceX y:_pieceY + 1]) {
		_pieceY++;
	} else {
		[self lockPiece];
	}
	[self syncActive];
}

- (void)lockPiece {
	for (int y = 0; y < 4; y++) {
		for (int x = 0; x < 4; x++) {
			if (!_piece[y * 4 + x]) continue;
			int bx = _pieceX + x, by = _pieceY + y;
			if (by >= 0 && by < 20 && bx >= 0 && bx < 10) self.board.cells[by * 10 + bx] = @(_pieceColor);
		}
	}
	[self clearLines];
	[self spawn];
	[self updateScore];
}

- (void)clearLines {
	int cleared = 0;
	for (int y = 19; y >= 0; y--) {
		BOOL full = YES;
		for (int x = 0; x < 10; x++) if (!self.board.cells[y * 10 + x].intValue) { full = NO; break; }
		if (!full) continue;
		cleared++;
		for (int yy = y; yy > 0; yy--) {
			for (int x = 0; x < 10; x++) self.board.cells[yy * 10 + x] = self.board.cells[(yy - 1) * 10 + x];
		}
		for (int x = 0; x < 10; x++) self.board.cells[x] = @0;
		y++; // recheck the row that just shifted down
	}
	if (cleared) {
		self.lines += cleared;
		self.score += cleared * 100 * cleared;
		[self.board setNeedsDisplay];
		if (self.timer) {
			[self.timer invalidate];
			CGFloat interval = MAX(0.15, 0.65 - self.lines * 0.015);
			self.timer = [NSTimer scheduledTimerWithTimeInterval:interval target:self selector:@selector(tick) userInfo:nil repeats:YES];
		}
	}
}

- (void)goLeft { if (!self.over && ![self collidesX:_pieceX - 1 y:_pieceY]) { _pieceX--; [self syncActive]; } }
- (void)goRight { if (!self.over && ![self collidesX:_pieceX + 1 y:_pieceY]) { _pieceX++; [self syncActive]; } }
- (void)goDown {
	if (self.over) return;
	if (![self collidesX:_pieceX y:_pieceY + 1]) { _pieceY++; [self syncActive]; }
	else { [self lockPiece]; [self syncActive]; }
}
- (void)hardDrop {
	if (self.over) return;
	while (![self collidesX:_pieceX y:_pieceY + 1]) _pieceY++;
	[self lockPiece];
	[self syncActive];
}

- (void)rotate {
	if (self.over) return;
	int tmp[16];
	for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) tmp[x * 4 + (3 - y)] = _piece[y * 4 + x];
	int old[16];
	memcpy(old, _piece, sizeof(old));
	memcpy(_piece, tmp, sizeof(tmp));
	if ([self collidesX:_pieceX y:_pieceY]) memcpy(_piece, old, sizeof(old));
	[self syncActive];
}

@end

#pragma mark - Flappy

@interface FlappyBoard : UIView
@property (nonatomic) CGFloat birdY;
@property (nonatomic) CGFloat birdX;
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *pipes;
@property (nonatomic) NSInteger score;
@property (nonatomic) BOOL over;
@property (nonatomic) BOOL started;
@end
@implementation FlappyBoard
- (void)drawRect:(CGRect)rect {
	CGContextRef ctx = UIGraphicsGetCurrentContext();
	CGRect b = self.bounds;
	CGContextSetFillColorWithColor(ctx, RGB(112, 197, 206).CGColor);
	CGContextFillRect(ctx, b);
	// pipes
	for (NSMutableDictionary *p in self.pipes) {
		CGFloat x = [p[@"x"] doubleValue];
		CGFloat gap = [p[@"gap"] doubleValue];
		CGFloat w = 62;
		CGFloat gapH = 168;
		CGRect top = CGRectMake(x, 0, w, gap - gapH / 2);
		CGRect bottom = CGRectMake(x, gap + gapH / 2, w, b.size.height - (gap + gapH / 2));
		CGContextSetFillColorWithColor(ctx, RGB(90, 170, 70).CGColor);
		CGContextFillRect(ctx, top);
		CGContextFillRect(ctx, bottom);
		CGContextSetFillColorWithColor(ctx, RGB(60, 130, 50).CGColor);
		CGContextFillRect(ctx, CGRectMake(x - 4, CGRectGetMaxY(top) - 18, w + 8, 18));
		CGContextFillRect(ctx, CGRectMake(x - 4, CGRectGetMinY(bottom), w + 8, 18));
	}
	// ground
	CGContextSetFillColorWithColor(ctx, RGB(222, 216, 150).CGColor);
	CGContextFillRect(ctx, CGRectMake(0, b.size.height - 20, b.size.width, 20));
	// bird
	CGRect bird = CGRectMake(self.birdX - 16, self.birdY - 14, 40, 30);
	CGContextSetFillColorWithColor(ctx, RGB(250, 210, 50).CGColor);
	CGContextFillEllipseInRect(ctx, bird);
	CGContextSetFillColorWithColor(ctx, RGB(240, 120, 40).CGColor);
	CGContextFillEllipseInRect(ctx, CGRectMake(CGRectGetMaxX(bird) - 6, CGRectGetMinY(bird) + 11, 12, 7));
	CGContextSetFillColorWithColor(ctx, [UIColor blackColor].CGColor);
	CGContextFillEllipseInRect(ctx, CGRectMake(CGRectGetMinX(bird) + 22, CGRectGetMinY(bird) + 6, 5, 5));
	// score
	NSString *s = [NSString stringWithFormat:@"%ld", (long)self.score];
	[s drawInRect:CGRectMake(0, 30, b.size.width, 60) withAttributes:@{NSFontAttributeName: [UIFont boldSystemFontOfSize:44], NSForegroundColorAttributeName: [UIColor whiteColor]}];
	if (self.over) {
		NSString *t = @"GAME OVER";
		NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
		ps.alignment = NSTextAlignmentCenter;
		[t drawInRect:CGRectMake(0, b.size.height / 2 - 60, b.size.width, 40) withAttributes:@{NSFontAttributeName: [UIFont boldSystemFontOfSize:30], NSForegroundColorAttributeName: [UIColor whiteColor], NSParagraphStyleAttributeName: ps}];
		NSString *h = @"Tap to play again";
		[h drawInRect:CGRectMake(0, b.size.height / 2 - 10, b.size.width, 30) withAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:18], NSForegroundColorAttributeName: [UIColor whiteColor], NSParagraphStyleAttributeName: ps}];
	}
}
@end

@interface FlappyVC : UIViewController
@property (nonatomic, strong) FlappyBoard *board;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic) CGFloat velocity;
@property (nonatomic) CGFloat spawnTimer;
@property (nonatomic) NSInteger score;
@property (nonatomic) BOOL over;
@property (nonatomic) BOOL running;
@end

@implementation FlappyVC

- (void)viewDidLoad {
	[super viewDidLoad];
	self.title = @"Flappy";
	self.view.backgroundColor = RGB(112, 197, 206);
	self.board = [[FlappyBoard alloc] init];
	self.board.pipes = [NSMutableArray array];
	self.board.birdX = 100;
	[self.view addSubview:self.board];
	UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped)];
	[self.view addGestureRecognizer:tap];
	self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"New" style:UIBarButtonItemStylePlain target:self action:@selector(newGame)];
}

- (void)viewDidLayoutSubviews {
	[super viewDidLayoutSubviews];
	self.board.frame = self.view.bounds;
}

- (void)viewDidAppear:(BOOL)animated {
	[super viewDidAppear:animated];
	if (!self.running && !self.over) [self newGame];
}

- (void)viewWillDisappear:(BOOL)animated {
	[super viewWillDisappear:animated];
	[self.timer invalidate];
	self.timer = nil;
}

- (void)newGame {
	[self.timer invalidate];
	self.timer = nil;
	self.board.pipes = [NSMutableArray array];
	self.board.birdY = CGRectGetHeight(self.board.bounds) / 2;
	self.board.score = 0;
	self.board.over = NO;
	self.board.started = YES;
	self.velocity = 0;
	self.spawnTimer = 0;
	self.score = 0;
	self.over = NO;
	self.running = YES;
	[self.board setNeedsDisplay];
	self.timer = [NSTimer scheduledTimerWithTimeInterval:1.0 / 30.0 target:self selector:@selector(step) userInfo:nil repeats:YES];
}

- (void)tapped {
	if (!self.running) { [self newGame]; return; }
	self.velocity = -420;
}

- (void)step {
	CGRect b = self.board.bounds;
	CGFloat dt = 1.0 / 30.0;
	self.velocity += 1350 * dt;
	self.board.birdY += self.velocity * dt;
	self.spawnTimer += dt;
	if (self.spawnTimer > 1.55) {
		self.spawnTimer = 0;
		CGFloat gap = 90 + arc4random_uniform((uint32_t)MAX(1, (int)(b.size.height - 300)));
		[self.board.pipes addObject:[@{@"x": @(b.size.width + 20), @"gap": @(gap), @"scored": @0} mutableCopy]];
	}
	CGFloat speed = 155 * dt;
	NSMutableArray *keep = [NSMutableArray array];
	for (NSMutableDictionary *p in self.board.pipes) {
		CGFloat x = [p[@"x"] doubleValue] - speed;
		p[@"x"] = @(x);
		CGFloat gap = [p[@"gap"] doubleValue];
		CGRect bird = CGRectMake(self.board.birdX - 14, self.board.birdY - 12, 30, 26);
		CGRect top = CGRectMake(x, 0, 62, gap - 84);
		CGRect bottom = CGRectMake(x, gap + 84, 62, b.size.height - (gap + 84));
		if (CGRectIntersectsRect(bird, top) || CGRectIntersectsRect(bird, bottom)) [self die];
		if (x + 62 < self.board.birdX - 14 && ![p[@"scored"] boolValue]) {
			p[@"scored"] = @YES;
			self.score++;
			self.board.score = self.score;
		}
		if (x > -80) [keep addObject:p];
	}
	self.board.pipes = keep;
	if (self.board.birdY > b.size.height - 26 || self.board.birdY < 10) [self die];
	[self.board setNeedsDisplay];
}

- (void)die {
	if (self.over) return;
	self.over = YES;
	self.running = NO;
	self.board.over = YES;
	[self.timer invalidate];
	self.timer = nil;
	[self.board setNeedsDisplay];
}

@end

#pragma mark - Snake

@interface SnakeBoard : UIView
@property (nonatomic, strong) NSMutableArray<NSNumber *> *snake;
@property (nonatomic) int food;
@property (nonatomic) int dirX, dirY;
@property (nonatomic) BOOL over;
@end
@implementation SnakeBoard
- (void)drawRect:(CGRect)rect {
	CGContextRef ctx = UIGraphicsGetCurrentContext();
	CGContextSetFillColorWithColor(ctx, RGB(22, 30, 24).CGColor);
	CGContextFillRect(ctx, self.bounds);
	CGFloat cw = CGRectGetWidth(self.bounds) / 20.0;
	CGFloat ch = CGRectGetHeight(self.bounds) / 20.0;
	for (int i = 0; i < 400; i++) {
		if ((i % 20 + i / 20) & 1) {
			CGContextSetFillColorWithColor(ctx, RGBA(255, 255, 255, 0.025).CGColor);
			CGContextFillRect(ctx, CGRectMake((i % 20) * cw, (i / 20) * ch, cw, ch));
		}
	}
	CGRect f = CGRectMake((self.food % 20) * cw + 3, (self.food / 20) * ch + 3, cw - 6, ch - 6);
	CGContextSetFillColorWithColor(ctx, RGB(230, 70, 70).CGColor);
	CGContextFillEllipseInRect(ctx, f);
	BOOL head = YES;
	for (NSNumber *n in self.snake) {
		int i = n.intValue;
		CGRect r = CGRectMake((i % 20) * cw + 1, (i / 20) * ch + 1, cw - 2, ch - 2);
		CGContextSetFillColorWithColor(ctx, (head ? RGB(130, 230, 120) : RGB(70, 170, 80)).CGColor);
		CGContextFillRect(ctx, r);
		head = NO;
	}
}
@end

@interface SnakeVC : UIViewController
@property (nonatomic, strong) SnakeBoard *board;
@property (nonatomic, strong) UILabel *scoreLabel;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, strong) NSMutableArray<UIButton *> *buttons;
@property (nonatomic) NSInteger score;
@property (nonatomic) BOOL over;
@end

@implementation SnakeVC

- (void)viewDidLoad {
	[super viewDidLoad];
	self.title = @"Snake";
	self.view.backgroundColor = RGB(18, 24, 20);
	self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"New" style:UIBarButtonItemStylePlain target:self action:@selector(newGame)];
	self.board = [[SnakeBoard alloc] init];
	self.board.snake = [NSMutableArray array];
	self.board.layer.cornerRadius = 6;
	self.board.clipsToBounds = YES;
	[self.view addSubview:self.board];
	self.scoreLabel = MakeLabel(@"", 16, [UIColor whiteColor]);
	[self.view addSubview:self.scoreLabel];

	self.buttons = [NSMutableArray array];
	NSArray *titles = @[@"◀", @"▲", @"▼", @"▶"];
	NSArray *sels = @[@"left", @"up", @"down", @"right"];
	for (int i = 0; i < 4; i++) {
		UIButton *b = MakeButton(titles[i], RGB(45, 70, 52), self, NSSelectorFromString(sels[i]));
		[self.view addSubview:b];
		[self.buttons addObject:b];
	}
	for (int d = 0; d < 4; d++) {
		UISwipeGestureRecognizer *g = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swiped:)];
		g.direction = (UISwipeGestureRecognizerDirection)(1 << d);
		[self.view addGestureRecognizer:g];
	}
	[self newGame];
}

- (void)viewWillDisappear:(BOOL)animated {
	[super viewWillDisappear:animated];
	[self.timer invalidate];
	self.timer = nil;
}

- (void)viewDidLayoutSubviews {
	[super viewDidLayoutSubviews];
	CGRect safe = self.view.safeAreaLayoutGuide.layoutFrame;
	CGFloat top = CGRectGetMinY(safe) + 4;
	self.scoreLabel.frame = CGRectMake(CGRectGetMinX(safe) + 8, top, 180, 26);
	CGFloat size = MIN(CGRectGetWidth(safe) - 24, CGRectGetHeight(safe) - 26 - 64);
	self.board.frame = CGRectMake(CGRectGetMidX(safe) - size / 2, top + 28, size, size);
	CGFloat y = CGRectGetMaxY(self.board.frame) + 8;
	CGFloat gap = 8, total = CGRectGetWidth(safe) - 24;
	CGFloat w = (total - gap * 3) / 4.0;
	for (int i = 0; i < 4; i++) self.buttons[i].frame = CGRectMake(12 + i * (w + gap), y, w, 42);
}

- (void)newGame {
	[self.timer invalidate];
	self.board.snake = [NSMutableArray array];
	/*
	 * The head is index 0 (see -step and -drawRect), so build the body
	 * behind it: for a rightward start the head is the rightmost cell and
	 * the two tail cells are to its left.  Otherwise the snake would first
	 * "move" into its own body and die immediately.
	 */
	int start = 10 * 20 + 5;
	for (int i = 0; i < 3; i++) [self.board.snake addObject:@(start - i)];
	self.board.dirX = 1;
	self.board.dirY = 0;
	self.board.over = NO;
	self.board.food = [self randomFood];
	self.score = 0;
	self.over = NO;
	self.scoreLabel.text = @"0";
	[self.board setNeedsDisplay];
	self.timer = [NSTimer timerWithTimeInterval:0.16 target:self selector:@selector(step) userInfo:nil repeats:YES];
	/* Common modes: keep stepping while a swipe/finger is down. */
	[[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
}

- (int)randomFood {
	while (1) {
		int f = arc4random_uniform(400);
		if (![self.board.snake containsObject:@(f)]) return f;
	}
}

- (void)swiped:(UISwipeGestureRecognizer *)g {
	if (g.direction == UISwipeGestureRecognizerDirectionLeft) [self left];
	else if (g.direction == UISwipeGestureRecognizerDirectionRight) [self right];
	else if (g.direction == UISwipeGestureRecognizerDirectionUp) [self up];
	else [self down];
}

- (void)left { if (self.board.dirX != 1) { self.board.dirX = -1; self.board.dirY = 0; } }
- (void)right { if (self.board.dirX != -1) { self.board.dirX = 1; self.board.dirY = 0; } }
- (void)up { if (self.board.dirY != 1) { self.board.dirX = 0; self.board.dirY = -1; } }
- (void)down { if (self.board.dirY != -1) { self.board.dirX = 0; self.board.dirY = 1; } }

- (void)step {
	if (self.over) return;
	int head = self.board.snake.firstObject.intValue;
	int x = head % 20 + self.board.dirX;
	int y = head / 20 + self.board.dirY;
	if (x < 0 || x >= 20 || y < 0 || y >= 20) { [self die]; return; }
	int nh = y * 20 + x;
	/* The last cell is the tail and will be vacated this tick. */
	NSMutableArray *body = [self.board.snake mutableCopy];
	[body removeLastObject];
	if ([body containsObject:@(nh)]) { [self die]; return; }
	[self.board.snake insertObject:@(nh) atIndex:0];
	if (nh == self.board.food) {
		self.board.food = [self randomFood];
		self.score += 10;
		self.scoreLabel.text = [NSString stringWithFormat:@"%ld", (long)self.score];
	} else {
		[self.board.snake removeLastObject];
	}
	[self.board setNeedsDisplay];
}

- (void)die {
	self.over = YES;
	self.board.over = YES;
	[self.timer invalidate];
	self.timer = nil;
	UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Game over" message:[NSString stringWithFormat:@"Score %ld", (long)self.score] preferredStyle:UIAlertControllerStyleAlert];
	[a addAction:[UIAlertAction actionWithTitle:@"New game" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [self newGame]; }]];
	[self presentViewController:a animated:YES completion:nil];
}

@end

#pragma mark - Menu

@interface MenuViewController : UITableViewController
@end

@implementation MenuViewController

- (void)viewDidLoad {
	[super viewDidLoad];
	self.title = @"S8 Games";
	self.tableView.backgroundColor = RGB(24, 24, 30);
	self.tableView.separatorColor = RGB(50, 50, 60);
	self.navigationController.navigationBar.barStyle = UIBarStyleBlack;
	self.navigationController.navigationBar.translucent = NO;
	self.navigationController.navigationBar.barTintColor = RGB(30, 30, 38);
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return 4; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
	static NSString *ident = @"game";
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:ident];
	if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:ident];
	NSArray *titles = @[@"2048", @"Tetris", @"Flappy Bird", @"Snake"];
	NSArray *subs = @[@"Swipe to merge the tiles", @"Buttons below the board", @"Tap to flap through the pipes", @"Swipes or arrows; eat the apples"];
	cell.textLabel.text = titles[indexPath.row];
	cell.textLabel.textColor = [UIColor whiteColor];
	cell.detailTextLabel.text = subs[indexPath.row];
	cell.detailTextLabel.textColor = RGB(150, 150, 165);
	cell.backgroundColor = RGB(34, 34, 44);
	cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
	UIView *sel = [[UIView alloc] init];
	sel.backgroundColor = RGB(52, 52, 66);
	cell.selectedBackgroundView = sel;
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
	UIViewController *vc = nil;
	switch (indexPath.row) {
		case 0: vc = [[G2048VC alloc] init]; break;
		case 1: vc = [[TetrisVC alloc] init]; break;
		case 2: vc = [[FlappyVC alloc] init]; break;
		default: vc = [[SnakeVC alloc] init]; break;
	}
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	[self.navigationController pushViewController:vc animated:YES];
}

@end

#pragma mark - App

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
	self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
	self.window.backgroundColor = [UIColor blackColor];
	MenuViewController *menu = [[MenuViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
	UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:menu];
	self.window.rootViewController = nav;
	[self.window makeKeyAndVisible];
	return YES;
}

@end

int main(int argc, char *argv[]) {
	@autoreleasepool {
		return UIApplicationMain(argc, argv, nil, @"AppDelegate");
	}
}
