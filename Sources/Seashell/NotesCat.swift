import AppKit
import SeashellCore

/// The cat by the notes (Settings ▸ "Show a cat by your notes", off at first):
/// lying like a loaf on the Notes header, in the coat and by the name you
/// chose as you adopted it (`CatAdoption`): a gray tabby with white socks,
/// ginger, calico, tuxedo, black or white (`CatPalette`). It keeps you
/// company and reacts to what you do:
///
/// - It watches: its eyes follow the pointer over the panel, and the text
///   cursor as you type. It blinks now and then.
/// - Typing twitches an ear, and now and then (`CatPace`) it bats a paw at
///   your line.
/// - A new note: it hops into a note-shaped box for a moment. A to-do ticked:
///   a paw pat and a sparkle; ticking the last one gets happy eyes, hearts and
///   a purr.
///   Ticking the last of a long list (`NoteTextView.longList`) gets a hop too.
/// - Dragging a note up or down the list: its eyes follow the note, and it
///   nods once it's dropped in its new place.
/// - Pinning a note: it sits up proud and gives a slow blink. Moving one to
///   the Trash: it swats, then looks away as if nothing happened.
/// - Read Aloud: ears up, its head tilting while it listens, and no dozing off.
/// - Clicking it pets it; a few pets in a row (`PetStreak`) and it kneads.
/// - Stroking it, the pointer run along its back (`CatStroke`): it leans in
///   with happy eyes, and you feel it purr in the trackpad (`CatPurr`).
/// - A red dot (`RedDotArea`): it creeps along the header after it, crouches,
///   leaps and pats at it (`CatChase`); once it's gone, it looks about, trots
///   home and pretends nothing happened.
/// - Shelves: it nods at something dropped onto a shelf in the panel, waves a
///   paw at something dragged out of one, watches a file dragged over the
///   panel from another app and pounces as it comes near (`CatPounce`), and
///   puffs up when a big batch arrives (`ArrivalBurst`).
/// - Left alone, it grooms or plays with a pencil once (`CatIdle`); after a
///   few minutes it rests its chin on its paws, dozes off and tucks its tail
///   round. Typing, hovering over it or something arriving wakes it, with a
///   yawn and a stretch.
/// - Good morning: the first time the panel opens each day (from five, when
///   the nightcap comes off), it stretches, yawns and says "mrrp".
/// - What it has on goes by the Mac's date and time (`CatLook`): a Santa hat
///   in December, a pumpkin in October, and something of its own on a few
///   special days (a party blower, a heart balloon, a cake on a birthday,
///   roses on an anniversary, ...), most of which do something when clicked.
///   On a birthday and at Lunar New Year it celebrates each time the panel
///   opens. A black cat on Friday the 13th; a nightcap and sleepy eyes late
///   at night. In deep winter snow falls as the panel opens, if it has been
///   closed a while (`NotesSnow`), and it bats one of the flakes away.
///   Late at night stars twinkle over the header (`NotesStars`).
///
/// Drawn in code from the mock-up's shapes, on a 120 × 76 grid drawn with y
/// down and flipped to Core Animation's y up. Each part that moves (tail, body,
/// paws, head, ears, eyes) is its own layer, pivoting where it would. With
/// Reduce Motion it keeps its faces but doesn't move, and has no idle moves.
@MainActor
final class NotesCat: NSView {
    enum Reaction {
        case newNote
        /// A to-do ticked; `longList` when that was the last of ten or more.
        case ticked(allDone: Bool, longList: Bool = false)
        /// A note dragged to a new place in the list.
        case noteMoved
        case pinned
        case trashed
        /// Something dropped onto a shelf in the panel.
        case shelfDrop
        /// Something dragged out of a shelf.
        case dragOut
    }

    /// As wide as this for each point of height.
    static let aspect = CatPen.grid.width / CatPen.grid.height
    /// As tall as this at Small text, scaled with the text size, unless that
    /// leaves too little room above it (`height(under:)`).
    static let height: CGFloat = 48
    /// How far its tallest hat (the party hat's pompom) reaches above its
    /// head, on the drawing's grid.
    static let hatReach: CGFloat = 14

    /// The tallest it can be with `room` points between its paws and the edge
    /// above, its hats included.
    static func height(under room: CGFloat) -> CGFloat {
        (room * CatPen.grid.height / (CatPen.grid.height + hatReach)).rounded(.down)
    }

    /// Every cat there is (one, in the panel), for Read Aloud, arrivals and drags.
    private static let all = NSHashTable<NotesCat>.weakObjects()
    /// Read Aloud is reading: the cat listens.
    static var isListening = false {
        didSet {
            guard isListening != oldValue else { return }
            all.allObjects.forEach { $0.listeningChanged() }
        }
    }

    private static var arrivals = 0
    private static var burst = ArrivalBurst()
    /// How many things have arrived on the shelves since the panel was last
    /// open: more wakes a dozing cat; a big batch at once puffs it up.
    static func arrivalsChanged(to count: Int) {
        defer { arrivals = count }
        guard count > arrivals else { return }
        let big = burst.arrived(count - arrivals, at: ProcessInfo.processInfo.systemUptime)
        all.allObjects.forEach { big ? $0.puffUp() : $0.wake() }
    }

    /// A drag from another app moved to `point` on screen.
    static func dragMoved(to point: NSPoint) {
        all.allObjects.forEach { $0.dragMoved(to: point) }
    }

    private static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    // MARK: Layers

    private let art = CALayer()
    private let whole = CatPen.part(pivot: CatPen.point(60, 76))
    /// Holds the cat, so that in the box it can be cut off below the rim (`rim`).
    private let inBox = CatPen.layer()
    /// What shows of the cat in the box: what's above the box's rim, and beside
    /// the box only what's above the right flap's outer edge. It scales with
    /// the box, about the same point, so it follows the rim as the box springs
    /// up and shrinks away.
    private let rim: CALayer = {
        let rim = CatPen.part(pivot: CatPen.point(60, 77))
        let above = CAShapeLayer()
        above.fillColor = CGColor(gray: 0, alpha: 1)
        above.path = CatPen { $0.m(-200, -200); $0.l(300, -200); $0.l(300, -140); $0.l(108, 52); $0.l(-200, 52); $0.z() }.path
        rim.addSublayer(above)
        return rim
    }()
    private let tail = CatPen.part(pivot: CatPen.point(96, 52))
    private let body = CatPen.part(pivot: CatPen.point(61.5, 73.5))
    private let pawL = CatPen.part(pivot: CatPen.point(31, 76))
    private let pawR = CatPen.part(pivot: CatPen.point(52, 76.6))
    private let head = CatPen.part(pivot: CatPen.point(41, 51))
    private let earL = CatPen.part(pivot: CatPen.point(26, 22))
    private let earR = CatPen.part(pivot: CatPen.point(56, 22))
    /// The right paw held up to the face, for grooming.
    private let groomPaw = CatPen.part(pivot: CatPen.point(52, 62))
    /// Both paws under the chin, for resting it on them.
    private let pawsFront = CatPen.part(pivot: CatPen.point(41, 70))
    private let box = CatPen.part(pivot: CatPen.point(60, 77))
    private let pencil = CatPen.part(pivot: CatPen.point(4, 72))
    private let pumpkin = CatPen.part(pivot: CatPen.point(9, 76))
    private let santa = CALayer()
    // What it has for the day (`CatLook`), each shown only on its own day.
    private let partyHat = CatPen.layer()
    private let crown = CatPen.layer()
    private let nightcap = CatPen.layer()
    private let disguise = CatPen.layer()
    private let blower = CatPen.layer()
    private let blowerRolled = CatPen.layer()
    private let blowerOut = CatPen.layer()
    private let butterfly = CatPen.layer()
    private let wings = CatPen.part(pivot: CatPen.point(63, -1))
    /// In front of the body and swaying with the tail: what's tied to its tip.
    private let tailFront = CatPen.part(pivot: CatPen.point(96, 52))
    private let balloon = CatPen.part(pivot: CatPen.point(104, 19.5))
    private let lantern = CatPen.part(pivot: CatPen.point(104, 21.5))
    private var lanternGlow = CAShapeLayer()
    /// On the header beside its paws, staying put when it hops.
    private let ground = CatPen.layer()
    private let cake = CatPen.layer()
    private let flame = CatPen.part(pivot: CatPen.point(10, 42))
    private var cakeHalo = CAShapeLayer()
    private var smoke = CAShapeLayer()
    private let jack = CatPen.layer()
    private var jackHalo = CAShapeLayer()
    private let jackFace = CatPen.layer()
    private let present = CatPen.layer()
    private let lid = CatPen.part(pivot: CatPen.point(10.5, 56))
    private let yarn = CatPen.layer()
    private let frog = CatPen.layer()
    private let dish = CatPen.layer()
    private let fish = CatPen.layer()
    private let roses = CatPen.layer()
    private let envelope = CatPen.layer()
    private var flapShut = CAShapeLayer()
    private var flapOpen = CAShapeLayer()
    private let sparkler = CatPen.layer()
    private var sparklerHalo = CAShapeLayer()
    private let fizz = CAEmitterLayer()
    /// A string of firecrackers to its left, for Lunar New Year.
    private let firecrackers = CatPen.layer()
    private var crackers: [CALayer] = []
    /// Confetti, sparks and the like, in front of everything.
    private let fx = CatPen.layer()
    private var plainEyes: [CAShapeLayer] = []
    private var slitEyes: [CAShapeLayer] = []
    private var tailShapes: [CAShapeLayer] = []
    private var fuzz = CAShapeLayer()
    private var openEyes: [CALayer] = []
    private var looks: [CALayer] = []
    private var happyEyes: [CAShapeLayer] = []
    private var shutEyes: [CAShapeLayer] = []
    private var lids: [CAShapeLayer] = []
    private var blushes: [CAShapeLayer] = []
    private var smile = CAShapeLayer()
    private var flatMouth = CAShapeLayer()
    private var openMouth = CAShapeLayer()
    private let yawnMouth = CALayer()
    private var tongue = CAShapeLayer()

    /// The tail upright (as it sits), lying on the ledge behind, tucked round
    /// behind the body with its tip by the front paw, and tucked into the new
    /// note's box, below the rim. Same number of points each, so one turns
    /// into the next.
    private static let tailUp = CatPen { $0.m(96, 52); $0.c(108, 47, 117, 35, 111, 22); $0.c(109, 18, 105, 18, 104, 21) }.path
    private static let tailDown = CatPen { $0.m(99, 68); $0.c(110, 73, 122, 75.5, 131, 74); $0.c(135, 73.3, 138, 72, 138.5, 69.5) }.path
    private static let tailInBox = CatPen { $0.m(98, 60); $0.c(104, 62, 106, 66, 102, 70); $0.c(100, 72, 96, 71, 95, 69) }.path
    private static let tailTucked = CatPen { $0.m(99, 68); $0.c(111, 74, 96, 70, 72, 69); $0.c(40, 68, 3, 73, 7, 57.5) }.path

    private enum Ink {
        case fur, tailLine, tailFur, stripe, orangePatch, brownPatch, sock, muzzle, earInside, eye, iris, pupil, eyeLine, glint
        case nose, blush, mouthLine, mouthInside, whisker
        case fuzz, toe, yawnInside, tongue, hatRed, hatTrim, boxFace, boxFlap, boxFold, boxLine
        case pencilWood, pencilTip, pencilLead, pencilBand, pencilRubber, pumpkin, pumpkinStem
        /// A prop's own colors, the same in both appearances; `alpha` is the fill's.
        case paint(UInt32?, UInt32? = nil, alpha: CGFloat = 1)
    }
    private var inked: [(layer: CAShapeLayer, ink: Ink)] = []

    // MARK: State

    /// The panel is open (and the cat turned on).
    private var isShown = false
    private var isRunning: Bool { isShown && !isHiddenOrHasHiddenAncestor && window != nil }

    /// What it's in the middle of, for its face and pose. Several can go on
    /// at once (proud with happy eyes, say); each is set and cleared by the
    /// move that does it, and closing the panel clears them all.
    private struct Doing: OptionSet {
        let rawValue: Int
        static let asleep = Doing(rawValue: 1 << 0)
        static let happy = Doing(rawValue: 1 << 1)
        static let proud = Doing(rawValue: 1 << 2)
        static let slowBlinking = Doing(rawValue: 1 << 3)
        static let innocent = Doing(rawValue: 1 << 4)
        static let sayingMrrp = Doing(rawValue: 1 << 5)
        static let yawning = Doing(rawValue: 1 << 6)
        static let stretching = Doing(rawValue: 1 << 7)
        static let grooming = Doing(rawValue: 1 << 8)
        static let licking = Doing(rawValue: 1 << 9)
        static let drowsy = Doing(rawValue: 1 << 10)
        static let chinDown = Doing(rawValue: 1 << 11)
        static let puffed = Doing(rawValue: 1 << 12)
        static let hunting = Doing(rawValue: 1 << 13)
        static let boxed = Doing(rawValue: 1 << 14)
        /// Looking straight at you, after knocking the pencil off.
        static let staring = Doing(rawValue: 1 << 15)
        /// Watching something go: a frog leaping off, a butterfly fluttering away.
        static let startled = Doing(rawValue: 1 << 16)
        /// Under your pointer, leaning into it.
        static let stroked = Doing(rawValue: 1 << 17)
        /// In the air, at the red dot.
        static let leaping = Doing(rawValue: 1 << 18)
        /// Eyes wide.
        static let alert: Doing = [.puffed, .hunting, .startled, .leaping]
        /// Busy with something that an idle move would interrupt.
        static let busy: Doing = [.asleep, .chinDown, .hunting, .boxed, .puffed, .yawning, .stroked, .leaping]
        /// Eyes shut already, or about to be, so no blink.
        static let notBlinking: Doing = [.asleep, .happy, .slowBlinking, .yawning, .grooming, .stroked]
    }

    /// The face always shows what it's doing.
    private var doing: Doing = [] {
        didSet { if doing != oldValue { updateFace() } }
    }
    /// Until when (system uptime) happy eyes are wanted: whatever wants them
    /// longest, so a short move can't end a longer one's.
    private var happyUntil: TimeInterval = 0
    /// When the quiet spell last started over (system uptime).
    private var quietSince: TimeInterval?
    /// Where the eyes look, in grid points from the middle.
    private var gaze = CGPoint.zero
    private var pace = CatPace()
    private var petStreak = PetStreak()
    private var pounce = CatPounce()
    private var stroke = CatStroke()
    private let purring = PurrTaps()
    /// Which way it leans while it's stroked, toward the pointer: -1 left to 1 right.
    private var lean: CGFloat = 0
    /// After the red dot, until it's back home.
    private var chase: CatChase?
    private var chaseLink: CADisplayLink?
    private var chaseFrame: CFTimeInterval?
    /// The red dot on screen, for its eyes to follow as it moves too.
    private var dot: NSPoint?
    /// It has leapt at the dot, so it has something to live down.
    private var hasLeapt = false
    private var pending: [String: Task<Void, Never>] = [:]
    private var loops: [String: Task<Void, Never>] = [:]
    private weak var pointerHost: NSView?
    private var pointerArea: NSTrackingArea?
    private var hoverArea: NSTrackingArea?
    private var dayObserver: (any NSObjectProtocol)?
    /// What it has on now.
    private var today = CatLook()
    /// Props clicked away (a balloon popped, a candle blown out) until the panel next opens.
    private var used: Set<Prop> = []

    /// Its coat, except on Friday the 13th.
    var coat = CatCoat.standard {
        didSet { if coat != oldValue { wearCoat() } }
    }
    /// Shown when you point at it; empty if it has none.
    var name = "" {
        didSet { toolTip = name.isEmpty ? nil : name }
    }
    /// A picture of it, for choosing its coat: nothing on for the day, and it
    /// doesn't react to what goes on in Seashell.
    private let isPortrait: Bool

    init(isPortrait: Bool = false) {
        self.isPortrait = isPortrait
        super.init(frame: .zero)
        wantsLayer = true
        art.anchorPoint = .zero
        art.bounds = CGRect(origin: .zero, size: CatPen.grid)
        layer?.addSublayer(art)
        inBox.addSublayer(whole)
        art.addSublayer(inBox)
        draw()
        resetProps()
        restoreDayProps()
        updateLook()
        guard !isPortrait else { return }
        Self.all.add(self)
        // At midnight, so a new day brings its things while the panel stays open.
        dayObserver = NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateLook() }
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: Drawing

    private func draw() {
        // The tail, upright behind the body: an outline, then the fur.
        tailShapes = [shape(Self.tailUp, .tailLine, in: tail, width: 9.4), shape(Self.tailUp, .tailFur, in: tail, width: 7)]
        let bodyPath = CatPen {
            $0.m(16, 63); $0.c(16, 41, 38, 33, 64, 33); $0.c(90, 33, 107, 43, 107, 59)
            $0.c(107, 69, 97, 73.5, 83, 73.5); $0.l(28, 73.5); $0.c(20, 73.5, 16, 69, 16, 63); $0.z()
        }.path
        // Puffed up, a dashed outline round the body reads as fur on end.
        fuzz = shape(bodyPath, .fuzz, in: body, width: 5)
        fuzz.lineDashPattern = [1.6, 1.5]
        fuzz.lineCap = .butt
        shape(bodyPath, .fur, in: body, width: 1.3)
        shape(CatPen { $0.ellipse(82, 44, 14, 8.5, turn: -12) }.path, .orangePatch, in: body)
        shape(CatPen { $0.ellipse(60, 58, 9, 6.5, turn: -12); $0.ellipse(98, 60, 6.5, 7, turn: -12) }.path, .brownPatch, in: body)
        shape(CatPen {
            $0.m(70, 35); $0.q(75, 41, 72, 48); $0.m(82, 37); $0.q(87, 43, 84, 50); $0.m(93, 42); $0.q(97, 47, 95, 53)
        }.path, .stripe, in: body, width: 2)
        shape(CatPen { $0.ellipse(31, 71.5, 8, 4.6) }.path, .sock, in: pawL, width: 1.1)
        shape(CatPen { $0.ellipse(52, 72, 8, 4.6) }.path, .sock, in: pawR, width: 1.1)
        drawPumpkin()
        drawPencil()
        drawHead()
        drawHeadProps()
        drawTailProps()
        drawGround()
        drawFirecrackers()
        shape(CatPen { $0.ellipse(52, 62, 7.6, 4.8, turn: -30) }.path, .sock, in: groomPaw, width: 1.1)
        shape(CatPen { $0.m(47.6, 60.2); $0.l(49.2, 62.4); $0.m(50.6, 58.6); $0.l(52.2, 60.8) }.path, .toe, in: groomPaw, width: 0.9)
        shape(CatPen { $0.ellipse(33, 69.5, 7.6, 4.4); $0.ellipse(49, 69.8, 7.6, 4.4) }.path, .sock, in: pawsFront, width: 1.1)
        // Front to back: the raised paw goes in front of the face.
        for part in [tail, body, tailFront, pumpkin, pencil, pawL, head, pawR, groomPaw, pawsFront] { whole.addSublayer(part) }
        drawBox()
        for layer in [ground, firecrackers, box, fx] { art.addSublayer(layer) }
    }

    /// The head, drawn around its middle at (41, 36).
    private func drawHead() {
        let at = (x: CGFloat(41), y: CGFloat(36))
        for (ear, side) in [(earL, CGFloat(-1)), (earR, CGFloat(1))] {
            shape(CatPen(at) { $0.m(25 * side, -7); $0.l(21.5 * side, -33); $0.l(5 * side, -21); $0.z() }.path, .fur, in: ear, width: 1.3)
            shape(CatPen(at) { $0.m(20.6 * side, -13); $0.l(19 * side, -27); $0.l(10.5 * side, -19.6); $0.z() }.path, .earInside, in: ear)
            head.addSublayer(ear)
        }
        shape(CatPen(at) {
            $0.m(-28, 3); $0.c(-28, -15, -15, -24, 0, -24); $0.c(15, -24, 28, -15, 28, 3)
            $0.c(28, 16, 16, 22, 0, 22); $0.c(-16, 22, -28, 16, -28, 3); $0.z()
        }.path, .fur, in: head, width: 1.3)
        // A calico's patches, over one eye and behind the other.
        shape(CatPen(at) { $0.m(-27, -1); $0.c(-26, -14, -14, -23, -2, -23.2); $0.c(-3, -14, -10, -4, -27, -1); $0.z() }.path,
              .orangePatch, in: head)
        shape(CatPen(at) { $0.m(8, -22.6); $0.c(18, -20, 26, -11, 27, -1); $0.c(18, -5, 10, -12, 8, -22.6); $0.z() }.path,
              .brownPatch, in: head)
        shape(CatPen(at) { $0.m(-6.5, -21.5); $0.l(-5, -15.5); $0.m(0, -23); $0.l(0, -16.5); $0.m(6.5, -21.5); $0.l(5, -15.5) }.path,
              .stripe, in: head, width: 2)
        shape(CatPen(at) { $0.ellipse(0, 10.5, 11.5, 8.2) }.path, .muzzle, in: head)
        for side in [CGFloat(-1), 1] {
            blushes.append(shape(CatPen(at) { $0.ellipse(17.5 * side, 7.5, 4.4, 2.6) }.path, .blush, in: head))
        }
        for side in [CGFloat(-1), 1] {
            let center = (x: at.x + 11 * side, y: at.y - 1.5)
            let eye = CatPen.part(pivot: CatPen.point(center.x, center.y))
            let look = CALayer()
            look.frame = CGRect(origin: .zero, size: CatPen.grid)
            plainEyes.append(shape(CatPen(center) { $0.ellipse(0, 0, 5.4, 5.4) }.path, .eye, in: look))
            plainEyes.append(shape(CatPen(center) { $0.ellipse(-1.8, -2, 1.8, 1.8); $0.ellipse(1.9, 1.9, 0.8, 0.8) }.path, .glint, in: look))
            // A black cat's or a tuxedo's bright eyes with slit pupils.
            slitEyes.append(shape(CatPen(center) { $0.ellipse(0, 0, 5.4, 5.4) }.path, .iris, in: look, width: 0.6))
            slitEyes.append(shape(CatPen(center) { $0.ellipse(0, 0, 1.5, 4.2) }.path, .pupil, in: look))
            slitEyes.append(shape(CatPen(center) { $0.ellipse(-1.7, -2.1, 1.1, 1.1) }.path, .glint, in: look))
            eye.addSublayer(look)
            head.addSublayer(eye)
            openEyes.append(eye)
            looks.append(look)
            happyEyes.append(shape(CatPen(center) { $0.m(-4.6, 1.6); $0.q(0, -4.2, 4.6, 1.6) }.path, .eyeLine, in: head, width: 2))
            shutEyes.append(shape(CatPen(center) { $0.m(-4.6, -0.6); $0.q(0, 3.6, 4.6, -0.6) }.path, .eyeLine, in: head, width: 2))
            // Sleepy: an eyelid most of the way down, its edge curving down.
            lids.append(shape(CatPen(center) {
                $0.m(-6.3, 0.8); $0.c(-6.6, -3.5, -3.6, -6.4, 0, -6.4); $0.c(3.6, -6.4, 6.6, -3.5, 6.3, 0.8); $0.q(0, 4.2, -6.3, 0.8); $0.z()
            }.path, .fur, in: head, width: 1))
        }
        shape(CatPen(at) { $0.m(-2.8, 4.6); $0.q(0, 3.6, 2.8, 4.6); $0.q(1.3, 7.6, 0, 7.8); $0.q(-1.3, 7.6, -2.8, 4.6); $0.z() }.path,
              .nose, in: head)
        smile = shape(CatPen(at) { $0.m(0, 7.8); $0.q(-1.6, 10.8, -4.8, 10); $0.m(0, 7.8); $0.q(1.6, 10.8, 4.8, 10) }.path,
                      .mouthLine, in: head, width: 1.2)
        flatMouth = shape(CatPen(at) { $0.m(-3.6, 10.2); $0.l(3.6, 10.2) }.path, .mouthLine, in: head, width: 1.2)
        openMouth = shape(CatPen(at) { $0.ellipse(0, 11.4, 2.1, 2.4) }.path, .mouthInside, in: head)
        yawnMouth.frame = CGRect(origin: .zero, size: CatPen.grid)
        shape(CatPen(at) { $0.ellipse(0, 12.6, 5.2, 6.6) }.path, .yawnInside, in: yawnMouth)
        shape(CatPen(at) { $0.ellipse(0, 16.2, 3.4, 2.6) }.path, .tongue, in: yawnMouth)
        head.addSublayer(yawnMouth)
        // Licking: the tongue pokes out towards the raised paw.
        tongue = shape(CatPen(at) { $0.m(0.4, 9.4); $0.q(0.6, 14.6, 3.6, 14.4); $0.q(6.2, 13.8, 3.8, 9.2); $0.z() }.path, .tongue, in: head)
        let whiskers = shape(CatPen(at) {
            $0.m(-13, 8.5); $0.l(-28, 6); $0.m(-13, 11); $0.l(-28, 12.6); $0.m(13, 8.5); $0.l(28, 6); $0.m(13, 11); $0.l(28, 12.6)
        }.path, .whisker, in: head, width: 0.8)
        whiskers.opacity = 0.8
        // A Santa hat, tipped over the right ear.
        santa.frame = CGRect(origin: .zero, size: CatPen.grid)
        let hat = (x: at.x + 4, y: at.y - 21)
        shape(CatPen(hat, turn: 13) { $0.m(-13, 0); $0.c(-9, -9, -1, -20, 10, -25); $0.c(8, -17, 9, -8, 13, 0); $0.z() }.path,
              .hatRed, in: santa, width: 1)
        shape(CatPen(hat, turn: 13) { $0.roundedRect(-15, -3.5, 30, 7, radius: 3.5); $0.ellipse(10, -25, 4.2, 4.2) }.path,
              .hatTrim, in: santa, width: 0.8)
        head.addSublayer(santa)
    }

    /// A pencil lying on the header in front of the left paw, for knocking off.
    private func drawPencil() {
        let at = (x: CGFloat(4), y: CGFloat(71.8))
        shape(CatPen(at) { $0.m(0, -3.2); $0.l(-7.5, 0); $0.l(0, 3.2); $0.z() }.path, .pencilTip, in: pencil, width: 0.8)
        shape(CatPen(at) { $0.m(-5.4, -0.9); $0.l(-7.5, 0); $0.l(-5.4, 0.9); $0.z() }.path, .pencilLead, in: pencil)
        shape(CatPen(at) { $0.m(0, -3.2); $0.l(24, -3.2); $0.l(24, 3.2); $0.l(0, 3.2); $0.z() }.path, .pencilWood, in: pencil, width: 0.8)
        shape(CatPen(at) { $0.m(24, -3.2); $0.l(26.6, -3.2); $0.l(26.6, 3.2); $0.l(24, 3.2); $0.z() }.path, .pencilBand, in: pencil)
        shape(CatPen(at) {
            $0.m(26.6, -3.2); $0.l(29.6, -3.2); $0.q(31.4, -3.2, 31.4, 0); $0.q(31.4, 3.2, 29.6, 3.2); $0.l(26.6, 3.2); $0.z()
        }.path, .pencilRubber, in: pencil, width: 0.8)
    }

    /// A small pumpkin beside its front paws, for October.
    private func drawPumpkin() {
        let at = (x: CGFloat(9), y: CGFloat(66.4))
        for (x, rx, ry) in [(CGFloat(-5.5), CGFloat(6.6), CGFloat(8.6)), (5.5, 6.6, 8.6), (0, 6.4, 9.2)] {
            shape(CatPen(at) { $0.ellipse(x, 0, rx, ry) }.path, .pumpkin, in: pumpkin, width: 1)
        }
        shape(CatPen(at) { $0.m(0, -8.6); $0.c(0, -11.5, 1.5, -13.5, 3.8, -13.8) }.path, .pumpkinStem, in: pumpkin, width: 2.4)
    }

    /// An open note-yellow box with its flaps up, for a new note.
    private func drawBox() {
        shape(CatPen {
            $0.m(12, 52); $0.l(1, 41); $0.l(14, 38.5); $0.l(22, 52); $0.z()
            $0.m(108, 52); $0.l(119, 41); $0.l(106, 38.5); $0.l(98, 52); $0.z()
        }.path, .boxFlap, in: box, width: 1.2)
        shape(CatPen { $0.m(12, 52); $0.l(108, 52); $0.l(108, 77); $0.l(12, 77); $0.z() }.path, .boxFace, in: box, width: 1.2)
        shape(CatPen { $0.m(22, 61); $0.l(98, 61); $0.m(22, 67.5); $0.l(98, 67.5) }.path, .boxLine, in: box, width: 1)
        shape(CatPen { $0.m(96, 77); $0.l(108, 65); $0.l(108, 77); $0.z() }.path, .boxFold, in: box, width: 1)
    }

    // MARK: Drawing what it has for the day

    /// Hats, the blower, the disguise and the butterfly, on the head so they move with it.
    private func drawHeadProps() {
        // A party hat tipped over the right ear, for a birthday.
        let hat = (x: CGFloat(44), y: CGFloat(14))
        shape(CatPen(hat, turn: 14) { $0.m(-10, 0); $0.l(0, -25); $0.l(10, 0); $0.q(0, 2.2, -10, 0); $0.z() }.path,
              .paint(0xE2557F, 0xA3304F), in: partyHat, width: 1)
        shape(CatPen(hat, turn: 14) { $0.m(-6.9, -7.7); $0.l(7.5, -11.2); $0.m(-3.5, -16.3); $0.l(4.1, -18) }.path,
              .paint(nil, 0xFFD15C), in: partyHat, width: 2.6).lineCap = .butt
        shape(CatPen(hat, turn: 14) { $0.m(-10.6, -0.4); $0.q(0, 2.6, 10.6, -0.4) }.path, .paint(nil, 0xFFD15C), in: partyHat, width: 2.6)
        shape(CatPen(hat, turn: 14) { $0.ellipse(0, -25, 3.7, 3.7) }.path, .paint(0xFFD15C, 0xC99A1E), in: partyHat, width: 0.8)

        // A crown, for Cat Day.
        let top = (x: CGFloat(41), y: CGFloat(10))
        shape(CatPen(top, turn: -6) {
            $0.m(-11, 4); $0.l(-11.5, -4.5); $0.l(-5.5, 0); $0.l(0, -6.8); $0.l(5.5, 0); $0.l(11.5, -4.5); $0.l(11, 4); $0.q(0, 6.2, -11, 4); $0.z()
        }.path, .paint(0xFFD15C, 0xC99A1E), in: crown, width: 1)
        shape(CatPen(top, turn: -6) { $0.ellipse(-11.5, -4.5, 1.4, 1.4); $0.ellipse(0, -6.8, 1.4, 1.4); $0.ellipse(11.5, -4.5, 1.4, 1.4) }.path,
              .paint(0xFFD15C, 0xC99A1E), in: crown, width: 0.6)
        let jewels: [(CGFloat, CGFloat, CGFloat, UInt32)] = [(0, 0.6, 1.7, 0xE2557F), (-6.4, 2, 1.1, 0x5DCAA5), (6.4, 2, 1.1, 0x85B7EB)]
        for (x, y, r, color) in jewels {
            shape(CatPen(top, turn: -6) { $0.ellipse(x, y, r, r) }.path, .paint(color), in: crown)
        }

        // A nightcap drooping over the right ear, late at night.
        shape(CatPen {
            $0.m(26, 15); $0.c(30, 3, 46, -1, 57, 5); $0.c(64, 9, 69, 17, 70.5, 26); $0.c(66, 20, 61, 16.5, 55, 15.4); $0.q(40, 17.4, 26, 15); $0.z()
        }.path, .paint(0x5B7FD6, 0x2F4F9E), in: nightcap, width: 1)
        shape(CatPen {
            $0.m(46, 6.4); $0.l(46.8, 8); $0.l(48.6, 8.2); $0.l(47.3, 9.4); $0.l(47.6, 11.2)
            $0.l(46, 10.3); $0.l(44.4, 11.2); $0.l(44.7, 9.4); $0.l(43.4, 8.2); $0.l(45.2, 8); $0.z()
            $0.m(58, 11.6); $0.l(58.6, 12.8); $0.l(59.9, 13); $0.l(58.9, 13.9); $0.l(59.2, 15.2)
            $0.l(58, 14.6); $0.l(56.8, 15.2); $0.l(57.1, 13.9); $0.l(56.1, 13); $0.l(57.4, 12.8); $0.z()
        }.path, .paint(0xFFD15C), in: nightcap)
        shape(CatPen((40, 15), turn: -3) { $0.roundedRect(-15.5, -2.8, 32, 6.2, radius: 3) }.path,
              .paint(0xF4F4F6, 0xB4B4BE), in: nightcap, width: 0.8)
        shape(CatPen { $0.ellipse(70.5, 27, 3.6, 3.6) }.path, .paint(0xF4F4F6, 0xB4B4BE), in: nightcap, width: 0.8)

        // A disguise for April Fools' Day: bushy eyebrows, glasses, a big nose and a moustache.
        shape(CatPen { $0.m(23.5, 26); $0.q(30, 22.6, 36.5, 26); $0.m(45.5, 26); $0.q(52, 22.6, 58.5, 26) }.path,
              .paint(nil, 0x1F1F23), in: disguise, width: 2.8)
        shape(CatPen { $0.m(23, 33); $0.l(16.5, 30.5); $0.m(59, 33); $0.l(65.5, 30.5) }.path, .paint(nil, 0x1F1F23), in: disguise, width: 1.4)
        shape(CatPen { $0.ellipse(30, 34.5, 7.2, 7.2); $0.ellipse(52, 34.5, 7.2, 7.2) }.path,
              .paint(0xFFFFFF, 0x1F1F23, alpha: 0.18), in: disguise, width: 1.9)
        shape(CatPen { $0.m(37.2, 33.6); $0.q(41, 31.2, 44.8, 33.6) }.path, .paint(nil, 0x1F1F23), in: disguise, width: 1.9)
        shape(CatPen { $0.ellipse(41, 41.6, 4.8, 5.4) }.path, .paint(0xF2B49A, 0xB9785E), in: disguise, width: 1)
        shape(CatPen {
            $0.m(41, 45.6); $0.c(37, 43.4, 31.6, 44.2, 30, 48); $0.c(33.8, 46.9, 37.4, 47.8, 41, 47)
            $0.c(44.6, 47.8, 48.2, 46.9, 52, 48); $0.c(50.4, 44.2, 45, 43.4, 41, 45.6); $0.z()
        }.path, .paint(0x1F1F23), in: disguise)

        // A party blower in its mouth for New Year's Day: rolled up, or tooting.
        let coil = CatPen {
            $0.m(34, 47); $0.c(34, 42.4, 25.6, 42.4, 25.6, 47.4); $0.c(25.6, 51.4, 31.6, 51.4, 31.6, 48); $0.c(31.6, 46, 28.2, 46, 28.2, 48)
        }.path
        shape(coil, .paint(nil, 0x7F77DD), in: blowerRolled, width: 3.4)
        shape(coil, .paint(nil, 0xFFD15C), in: blowerRolled, width: 1.1).lineDashPattern = [2, 2.6]
        let tube = CatPen { $0.m(34, 47); $0.l(7, 50.6) }.path
        shape(tube, .paint(nil, 0x7F77DD), in: blowerOut, width: 3.8)
        let stripes = shape(tube, .paint(nil, 0xFFD15C), in: blowerOut, width: 3.8)
        stripes.lineDashPattern = [3, 3]
        stripes.lineCap = .butt
        shape(CatPen { $0.m(7, 50.6); $0.l(3, 46.6); $0.m(7, 50.6); $0.l(2.2, 51.2); $0.m(7, 50.6); $0.l(3.4, 55) }.path,
              .paint(nil, 0xFFD15C), in: blowerOut, width: 1.4)
        blower.addSublayer(blowerRolled)
        blower.addSublayer(blowerOut)
        let mouthpiece = CatPen { $0.m(41.5, 46.2); $0.l(34, 47) }.path
        shape(mouthpiece, .paint(nil, 0x9A9AA4), in: blower, width: 4.6)
        shape(mouthpiece, .paint(nil, 0xFFFFFF), in: blower, width: 3.2)

        for prop in [blower, disguise, partyHat, crown, nightcap] { head.addSublayer(prop) }

        // A butterfly on the tip of the right ear, for the first day of spring.
        let perch = (x: CGFloat(63), y: CGFloat(-1))
        shape(CatPen(perch, turn: -12) { $0.ellipse(-4.2, -2, 4.4, 3.4, turn: -25); $0.ellipse(4.2, -2, 4.4, 3.4, turn: 25) }.path,
              .paint(0xFFB547, 0xB86E0C), in: wings, width: 0.7)
        shape(CatPen(perch, turn: -12) { $0.ellipse(-3, 2.6, 2.8, 2.2, turn: 20); $0.ellipse(3, 2.6, 2.8, 2.2, turn: -20) }.path,
              .paint(0xF08A24, 0xB86E0C), in: wings, width: 0.7)
        shape(CatPen(perch, turn: -12) { $0.ellipse(-5, -2.6, 0.9, 0.9); $0.ellipse(5, -2.6, 0.9, 0.9) }.path, .paint(0xFFFFFF), in: wings)
        butterfly.addSublayer(wings)
        shape(CatPen(perch, turn: -12) { $0.ellipse(0, 0.4, 0.9, 3.6) }.path, .paint(0x3A3A40), in: butterfly)
        shape(CatPen(perch, turn: -12) { $0.m(-0.4, -3); $0.q(-2, -6, -2.8, -6.4); $0.m(0.4, -3); $0.q(2, -6, 2.8, -6.4) }.path,
              .paint(nil, 0x3A3A40), in: butterfly, width: 0.5)
        earR.addSublayer(butterfly)
    }

    /// A heart balloon for Valentine's Day and a lantern for Lunar New Year, tied to the tail's tip.
    private func drawTailProps() {
        shape(CatPen { $0.m(99, 9); $0.c(97.5, 12.5, 102, 15.5, 104, 19.5) }.path, .tailLine, in: balloon, width: 0.8)
        shape(CatPen {
            $0.m(99, 7); $0.c(89, 1, 87, -5, 90, -9); $0.c(92.6, -12.4, 97.4, -11.6, 99, -7.8)
            $0.c(100.6, -11.6, 105.4, -12.4, 108, -9); $0.c(111, -5, 109, 1, 99, 7); $0.z()
        }.path, .paint(0xE2445C, 0x9E2236), in: balloon, width: 1)
        shape(CatPen { $0.m(99, 7); $0.l(97.8, 9.2); $0.l(100.2, 9.2); $0.z() }.path, .paint(0xE2445C, 0x9E2236), in: balloon, width: 0.7)
        shape(CatPen { $0.ellipse(93.4, -6, 1.6, 2.6, turn: 30) }.path, .paint(0xFFFFFF, alpha: 0.6), in: balloon)

        lanternGlow = shape(CatPen { $0.ellipse(104, 34.5, 12.5, 12.5) }.path, .paint(0xFFB547), in: lantern)
        shape(CatPen { $0.m(104, 21.6); $0.l(104, 25.8) }.path, .paint(nil, 0xC99A1E), in: lantern, width: 0.9)
        shape(CatPen { $0.roundedRect(100.2, 25.6, 7.6, 2, radius: 0.6) }.path, .paint(0xFFD15C, 0xC99A1E), in: lantern, width: 0.7)
        shape(CatPen { $0.ellipse(104, 34.6, 8.4, 7.4) }.path, .paint(0xD9363E, 0x8F1D24), in: lantern, width: 1)
        shape(CatPen {
            $0.m(99.6, 28.4); $0.q(96.4, 34.6, 99.6, 40.8); $0.m(104, 27.4); $0.l(104, 41.8); $0.m(108.4, 28.4); $0.q(111.6, 34.6, 108.4, 40.8)
        }.path, .paint(nil, 0xA82830), in: lantern, width: 0.8)
        shape(CatPen { $0.roundedRect(100.2, 41.6, 7.6, 2, radius: 0.6) }.path, .paint(0xFFD15C, 0xC99A1E), in: lantern, width: 0.7)
        shape(CatPen { $0.m(104, 43.6); $0.l(104, 47.2); $0.m(102.4, 49.4); $0.l(104, 46.6); $0.l(105.6, 49.4) }.path,
              .paint(nil, 0xE2443C), in: lantern, width: 1.3)
        tailFront.addSublayer(balloon)
        tailFront.addSublayer(lantern)
    }

    /// Things on the header beside its paws, one for each day that has one.
    private func drawGround() {
        drawCake()
        drawJackOLantern()
        drawPresent()
        drawCreatures()
        drawRosesAndEnvelope()
        drawSparkler()
        for prop in [cake, jack, present, frog, dish, roses, envelope, sparkler] { ground.addSublayer(prop) }
    }

    /// A birthday cake with a lit candle.
    private func drawCake() {
        shape(CatPen { $0.ellipse(10, 75.6, 11, 2.1) }.path, .paint(0xECECF0, 0xB4B4BE), in: cake, width: 0.8)
        shape(CatPen { $0.m(0.5, 60); $0.l(0.5, 73.6); $0.q(10, 76.2, 19.5, 73.6); $0.l(19.5, 60); $0.z() }.path,
              .paint(0xF5D9A8, 0xB98A52), in: cake, width: 1)
        shape(CatPen { $0.m(0.6, 67.2); $0.q(10, 69.6, 19.4, 67.2) }.path, .paint(nil, 0xF7A1BC), in: cake, width: 2)
        shape(CatPen {
            $0.m(0, 60); $0.q(0, 56.4, 10, 56.4); $0.q(20, 56.4, 20, 60); $0.l(20, 62); $0.q(18.6, 65, 17.2, 62.4); $0.q(15.6, 64.4, 14, 62.5)
            $0.q(12.2, 66, 10.4, 62.7); $0.q(8.6, 64.6, 6.8, 62.6); $0.q(5, 65.4, 3.4, 62.5); $0.q(1.8, 63.9, 0, 62); $0.z()
        }.path, .paint(0xF7A1BC, 0xC4607F), in: cake, width: 0.9)
        shape(CatPen { $0.ellipse(10, 58.6, 9.2, 1.9) }.path, .paint(0xFBC3D4), in: cake)
        let sprinkles: [(CGFloat, CGFloat, CGFloat, UInt32)] = [
            (4.5, 58.45, 20, 0x7F77DD), (6.7, 59.85, -30, 0x5DCAA5), (13.7, 59.45, 35, 0xE2557F), (16.3, 58.25, -15, 0x85B7EB),
        ]
        for (x, y, turn, color) in sprinkles {
            shape(CatPen((x, y), turn: turn) { $0.roundedRect(-1.1, -0.45, 2.2, 0.9, radius: 0.4) }.path, .paint(color), in: cake)
        }
        shape(CatPen { $0.roundedRect(8.6, 43, 2.8, 14.6, radius: 0.7) }.path, .paint(0x85B7EB, 0x3F7FB5), in: cake, width: 0.8)
        shape(CatPen { $0.m(8.8, 47); $0.l(11.2, 45.6); $0.m(8.8, 51); $0.l(11.2, 49.6); $0.m(8.8, 55); $0.l(11.2, 53.6) }.path,
              .paint(nil, 0xFFFFFF), in: cake, width: 1)
        shape(CatPen { $0.m(10, 43); $0.l(10, 41.4) }.path, .paint(nil, 0x55555C), in: cake, width: 0.8)
        smoke = shape(CatPen { $0.m(10, 40.5); $0.c(8, 37.5, 12, 35, 10, 32); $0.c(8.6, 29.6, 11, 27.6, 10, 25.2) }.path,
                      .paint(nil, 0x9A9AA4), in: cake, width: 1)
        cakeHalo = shape(CatPen { $0.ellipse(10, 37.4, 7, 7) }.path, .paint(0xFFD15C), in: cake)
        cakeHalo.opacity = 0.2
        shape(CatPen { $0.m(10, 30.6); $0.c(14.2, 35.2, 14.3, 39.4, 10, 42); $0.c(5.7, 39.4, 5.8, 35.2, 10, 30.6); $0.z() }.path,
              .paint(0xFFC93C, 0xE8912B), in: flame, width: 0.6)
        shape(CatPen { $0.m(10, 35); $0.c(11.9, 37.2, 11.9, 39.6, 10, 40.9); $0.c(8.1, 39.6, 8.1, 37.2, 10, 35); $0.z() }.path,
              .paint(0xFF8A3D), in: flame)
        cake.addSublayer(flame)
    }

    /// A glowing jack-o'-lantern, for Halloween.
    private func drawJackOLantern() {
        jackHalo = shape(CatPen { $0.ellipse(10.5, 65, 15, 15) }.path, .paint(0xFFB547), in: jack)
        jackHalo.opacity = 0.2
        for (x, y, rx, ry) in [(CGFloat(4.5), CGFloat(66), CGFloat(6.8), CGFloat(9.2)), (16.5, 66, 6.8, 9.2), (10.5, 65.8, 7.4, 9.8)] {
            shape(CatPen { $0.ellipse(x, y, rx, ry) }.path, .pumpkin, in: jack, width: 1)
        }
        shape(CatPen { $0.m(10.5, 56.2); $0.c(10.5, 53, 12, 51, 14.5, 50.6) }.path, .pumpkinStem, in: jack, width: 2.6)
        shape(CatPen {
            $0.m(5.4, 63.6); $0.l(8.8, 63.6); $0.l(7.1, 60.4); $0.z()
            $0.m(12.2, 63.6); $0.l(15.6, 63.6); $0.l(13.9, 60.4); $0.z()
            $0.m(4.4, 66.8); $0.q(10.5, 73.2, 16.6, 66.8); $0.l(14.8, 67.6); $0.l(13.6, 66.2); $0.l(12.3, 68.1)
            $0.l(10.5, 66.5); $0.l(8.7, 68.1); $0.l(7.4, 66.2); $0.l(6.2, 67.6); $0.z()
        }.path, .paint(0xFFD15C, 0xE8912B), in: jackFace, width: 0.5)
        jack.addSublayer(jackFace)
    }

    /// A present with yarn inside, for Christmas.
    private func drawPresent() {
        shape(CatPen { $0.ellipse(10.5, 56.6, 4.8, 4.8) }.path, .paint(0x7F77DD, 0x3C3489), in: yarn, width: 0.8)
        shape(CatPen { $0.m(7, 55); $0.q(10.5, 58, 14, 55.6); $0.m(6.6, 58.2); $0.q(10.5, 60.8, 14.4, 58.2); $0.m(9, 52.4); $0.q(12.6, 56, 11.8, 61) }.path,
              .paint(nil, 0xCECBF6), in: yarn, width: 0.8)
        present.addSublayer(yarn)
        shape(CatPen { $0.roundedRect(1, 60, 19, 15.6, radius: 0.8) }.path, .paint(0xD9363E, 0x8F1D24), in: present, width: 1)
        shape(CatPen { $0.roundedRect(9.3, 60.4, 2.4, 14.8, radius: 0) }.path, .paint(0xFFD15C), in: present)
        shape(CatPen { $0.roundedRect(0, 56, 21, 4.8, radius: 0.8) }.path, .paint(0xE04A52, 0x8F1D24), in: lid, width: 1)
        shape(CatPen { $0.roundedRect(9.3, 56.4, 2.4, 4, radius: 0) }.path, .paint(0xFFD15C), in: lid)
        shape(CatPen { $0.ellipse(7.4, 54.2, 3.4, 2.1, turn: -20); $0.ellipse(13.6, 54.2, 3.4, 2.1, turn: 20) }.path,
              .paint(0xFFD15C, 0xC99A1E), in: lid, width: 0.8)
        shape(CatPen { $0.ellipse(10.5, 55.4, 1.5, 1.5) }.path, .paint(0xFFD15C, 0xC99A1E), in: lid, width: 0.8)
        present.addSublayer(lid)
    }

    /// A frog for leap day, and a fish on a dish for Cat Day.
    private func drawCreatures() {
        let green = Ink.paint(0x7DBB52, 0x4F7F32)
        shape(CatPen { $0.ellipse(3.4, 73.6, 3.6, 1.9); $0.ellipse(17.6, 73.6, 3.6, 1.9) }.path, green, in: frog, width: 0.9)
        shape(CatPen { $0.ellipse(10.5, 69.6, 8, 5.6) }.path, green, in: frog, width: 1)
        shape(CatPen { $0.ellipse(6.4, 64.4, 2.8, 2.8); $0.ellipse(14.6, 64.4, 2.8, 2.8) }.path, green, in: frog, width: 0.9)
        shape(CatPen { $0.ellipse(6.4, 64.2, 1.7, 1.7); $0.ellipse(14.6, 64.2, 1.7, 1.7) }.path, .paint(0xFFFFFF), in: frog)
        shape(CatPen { $0.ellipse(6.6, 64.4, 0.9, 0.9); $0.ellipse(14.4, 64.4, 0.9, 0.9) }.path, .paint(0x2A2A30), in: frog)
        shape(CatPen { $0.m(6.6, 70); $0.q(10.5, 72.4, 14.4, 70) }.path, .paint(nil, 0x4F7F32), in: frog, width: 0.9)
        shape(CatPen { $0.ellipse(10.5, 71.6, 4.6, 2.2) }.path, .paint(0xC0DD97, alpha: 0.7), in: frog)

        shape(CatPen { $0.ellipse(11, 75.4, 11.5, 2.2) }.path, .paint(0xECECF0, 0xB4B4BE), in: dish, width: 0.8)
        let blue = Ink.paint(0x85B7EB, 0x3F7FB5)
        shape(CatPen { $0.m(2.5, 69); $0.c(6.5, 63, 15, 63.5, 18, 69); $0.c(15, 74.5, 6.5, 75, 2.5, 69); $0.z() }.path, blue, in: fish, width: 1)
        shape(CatPen { $0.m(18, 69); $0.l(22.6, 65); $0.l(22.2, 73); $0.z() }.path, blue, in: fish, width: 1)
        shape(CatPen { $0.m(9.4, 65.8); $0.q(11, 69, 9.4, 72.2) }.path, .paint(nil, 0x3F7FB5), in: fish, width: 0.8)
        shape(CatPen { $0.ellipse(6.2, 68, 1.1, 1.1) }.path, .paint(0x2A2A30), in: fish)
        dish.addSublayer(fish)
    }

    /// Roses in paper for an anniversary, and a red envelope for Lunar New Year.
    private func drawRosesAndEnvelope() {
        shape(CatPen { $0.m(6, 57.6); $0.l(9, 66); $0.m(12.6, 55.4); $0.l(11, 66); $0.m(16.2, 60.8); $0.l(12.8, 66) }.path,
              .paint(nil, 0x3B6D11), in: roses, width: 1)
        shape(CatPen { $0.ellipse(7.4, 62.6, 2.2, 1.1, turn: -40); $0.ellipse(14.8, 63.6, 2.2, 1.1, turn: 35) }.path,
              .paint(0x7DBB52, 0x4F7F32), in: roses, width: 0.5)
        for (x, y) in [(CGFloat(6), CGFloat(57.4)), (12.6, 54.8), (16.4, 60.6)] {
            shape(CatPen { $0.ellipse(x, y, 3.4, 3.4) }.path, .paint(0xD9363E, 0x8F1D24), in: roses, width: 0.8)
            shape(CatPen((x, y)) { $0.m(-1.8, 0.2); $0.q(0, -2.2, 1.8, 0.2); $0.q(0, 2.2, -0.9, 0.4) }.path, .paint(nil, 0x8F1D24), in: roses, width: 0.7)
        }
        shape(CatPen { $0.m(3.4, 64.4); $0.l(18.4, 63); $0.l(13.4, 76); $0.l(8.2, 76); $0.z() }.path, .paint(0xF4E9D8, 0xC9B48F), in: roses, width: 0.9)
        shape(CatPen { $0.m(8, 68.6); $0.q(10.6, 67.6, 13.6, 68.4) }.path, .paint(nil, 0xED93B1), in: roses, width: 1.6)
        shape(CatPen { $0.m(10.8, 68.2); $0.l(9, 71.2); $0.m(10.8, 68.2); $0.l(12.6, 71) }.path, .paint(nil, 0xED93B1), in: roses, width: 1)

        let at = (x: CGFloat(10), y: CGFloat(75))
        shape(CatPen(at, turn: -6) { $0.roundedRect(-8, -21, 16, 21.4, radius: 1.2) }.path, .paint(0xD9363E, 0x8F1D24), in: envelope, width: 1)
        flapShut = shape(CatPen(at, turn: -6) { $0.m(-7.6, -20.6); $0.l(0, -13.6); $0.l(7.6, -20.6); $0.z() }.path,
                         .paint(0xC42B33, 0x8F1D24), in: envelope, width: 0.9)
        flapOpen = shape(CatPen(at, turn: -6) { $0.m(-7.6, -20.6); $0.l(0, -27.8); $0.l(7.6, -20.6); $0.z() }.path,
                         .paint(0xC42B33, 0x8F1D24), in: envelope, width: 0.9)
        shape(CatPen(at, turn: -6) { $0.ellipse(0, -11.4, 3.4, 3.4) }.path, .paint(0xFFD15C, 0xC99A1E), in: envelope, width: 0.8)
        shape(CatPen(at, turn: -6) { $0.roundedRect(-1, -12.4, 2, 2, radius: 0) }.path, .paint(0xC99A1E), in: envelope)
        shape(CatPen(at, turn: -6) { $0.m(-6.4, -3.6); $0.l(6.4, -3.6) }.path, .paint(nil, 0xFFD15C), in: envelope, width: 1.3)
    }

    /// A fizzing sparkler, for New Year's Eve.
    private func drawSparkler() {
        shape(CatPen { $0.ellipse(10, 75.6, 4.4, 1.5) }.path, .paint(0xB4B2A9, 0x888780), in: sparkler, width: 0.7)
        shape(CatPen { $0.m(10, 75); $0.l(10, 49.5) }.path, .paint(nil, 0x9A9AA4), in: sparkler, width: 1.1)
        shape(CatPen { $0.m(10, 49.5); $0.l(10, 57) }.path, .paint(nil, 0x5F5E5A), in: sparkler, width: 2.4)
        sparklerHalo = shape(CatPen { $0.ellipse(10, 49, 5, 5) }.path, .paint(0xFFD15C), in: sparkler)
        sparklerHalo.opacity = 0.2
        fizz.frame = CGRect(origin: .zero, size: CatPen.grid)
        fizz.emitterPosition = CatPen.point(10, 49)
        fizz.birthRate = 0
        fizz.emitterCells = Self.sparks.map { hex in
            let cell = CAEmitterCell()
            cell.contents = Self.sparkImage
            cell.color = CatPen.color(hex)
            cell.birthRate = 16
            cell.lifetime = 0.35
            cell.lifetimeRange = 0.1
            cell.velocity = 32
            cell.velocityRange = 10
            cell.emissionRange = .pi * 2
            cell.yAcceleration = -30
            cell.spinRange = .pi * 4
            cell.scale = 0.1
            cell.alphaSpeed = -2.5
            return cell
        }
        sparkler.addSublayer(fizz)
    }

    /// A tiny bright dash for a spark.
    private static let sparkImage: CGImage? = {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 16, height: 7, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 7))
        return context.makeImage()
    }()

    /// A string of firecrackers that pops from the bottom up, for Lunar New Year's celebration.
    private func drawFirecrackers() {
        shape(CatPen { $0.m(-12, -18); $0.l(-12, 26) }.path, .paint(nil, 0x8F1D24), in: firecrackers, width: 0.9)
        for y in [CGFloat(22), 17.6, 13.2, 8.8, 4.4, 0] {
            for (x, turn) in [(CGFloat(-14.2), CGFloat(38)), (-9.8, -38)] {
                let cracker = CatPen.layer()
                shape(CatPen((x, y), turn: turn) { $0.roundedRect(-1.3, -3.2, 2.6, 6.4, radius: 0.8) }.path,
                      .paint(0xD9363E, 0x8F1D24), in: cracker, width: 0.6)
                shape(CatPen((x, y), turn: turn) { $0.roundedRect(-1.3, -3.2, 2.6, 1.4, radius: 0.5) }.path, .paint(0xFFD15C), in: cracker)
                firecrackers.addSublayer(cracker)
                crackers.append(cracker)
            }
        }
        shape(CatPen { $0.m(-12, 26); $0.l(-13.2, 29); $0.m(-12, 26); $0.l(-10.8, 29) }.path, .paint(nil, 0xD9363E), in: firecrackers, width: 1.1)
    }

    @discardableResult
    private func shape(_ path: CGPath, _ ink: Ink, in parent: CALayer, width: CGFloat = 0) -> CAShapeLayer {
        let layer = CAShapeLayer()
        layer.frame = CGRect(origin: .zero, size: CatPen.grid)
        layer.path = path
        layer.lineWidth = width
        layer.lineCap = .round
        layer.lineJoin = .round
        parent.addSublayer(layer)
        inked.append((layer, ink))
        return layer
    }

    /// Its coat for today: the one you chose, or black on Friday the 13th.
    private func wearCoat() {
        recolor()
        let slits = CatPalette.of(coatToday, dark: false).iris != nil
        instantly {
            plainEyes.forEach { $0.isHidden = slits }
            slitEyes.forEach { $0.isHidden = !slits }
        }
    }

    private var coatToday: CatCoat { today.day == .friday13 ? .black : coat }

    private func recolor() {
        let palette = CatPalette.of(coatToday, dark: effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        let fur = CatPen.color(palette.fur)
        let line = CatPen.color(palette.line)
        let sock = CatPen.color(palette.sock)
        let boxEdge = CatPen.color(0xB48E24)
        let pencilEdge = CatPen.color(0xB98A12)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (layer, ink) in inked {
            var fill: CGColor?
            var stroke: CGColor?
            switch ink {
            case .fur: fill = fur; stroke = line
            case .tailLine, .fuzz, .toe: stroke = line
            case .whisker: stroke = CatPen.color(palette.whisker)
            case .tailFur: stroke = fur
            case .stripe: stroke = palette.stripe.map { CatPen.color($0) }
            case .orangePatch: fill = palette.patches.map { CatPen.color($0.orange) }
            case .brownPatch: fill = palette.patches.map { CatPen.color($0.brown) }
            case .sock: fill = sock; stroke = line
            case .muzzle: fill = CatPen.color(palette.muzzle)
            case .earInside: fill = CatPen.color(palette.earInside)
            case .eye: fill = CatPen.color(palette.eye)
            case .iris: fill = palette.iris.map { CatPen.color($0) }; stroke = CatPen.color(0x1C1D21)
            case .pupil: fill = CatPen.color(0x1C1D21)
            case .eyeLine: stroke = CatPen.color(palette.closedEye)
            case .mouthLine: stroke = CatPen.color(palette.mouth)
            case .glint: fill = CatPen.color(0xFFFFFF)
            case .nose: fill = CatPen.color(0xE8909E)
            case .blush: fill = CatPen.color(0xEF7891, alpha: 0.5)
            case .mouthInside: fill = CatPen.color(0xC45C6E)
            case .yawnInside: fill = CatPen.color(0x8C3445)
            case .tongue: fill = CatPen.color(0xEF8FA0)
            case .hatRed: fill = CatPen.color(0xD9363E); stroke = CatPen.color(0x8F1D24)
            case .hatTrim: fill = CatPen.color(0xFBFBFB); stroke = CatPen.color(0xC9C9CF)
            case .boxFace: fill = CatPen.color(0xF7E7A6); stroke = boxEdge
            case .boxFlap: fill = CatPen.color(0xEAD58A); stroke = boxEdge
            case .boxFold: fill = CatPen.color(0xE3CB78); stroke = boxEdge
            case .boxLine: stroke = CatPen.color(0x967014, alpha: 0.45)
            case .pencilWood: fill = CatPen.color(0xF6C343); stroke = pencilEdge
            case .pencilTip: fill = CatPen.color(0xEDD2A6); stroke = pencilEdge
            case .pencilLead: fill = CatPen.color(0x3A3A3F)
            case .pencilBand: fill = CatPen.color(0xC7C9CF)
            case .pencilRubber: fill = CatPen.color(0xF19AA8); stroke = CatPen.color(0xC06878)
            case .pumpkin: fill = CatPen.color(0xF08A24); stroke = CatPen.color(0xB4561A)
            case .pumpkinStem: stroke = CatPen.color(0x5B8C3A)
            case .paint(let fillHex, let strokeHex, let alpha):
                fill = fillHex.map { CatPen.color($0, alpha: alpha) }
                stroke = strokeHex.map { CatPen.color($0) }
            }
            layer.fillColor = fill
            layer.strokeColor = stroke
        }
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        recolor()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        for (layer, _) in inked { layer.contentsScale = scale }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let scale = min(bounds.width / CatPen.grid.width, bounds.height / CatPen.grid.height)
        art.position = CGPoint(x: (bounds.width - CatPen.grid.width * scale) / 2, y: 0)
        art.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        CATransaction.commit()
    }

    // MARK: Showing

    /// The panel opened.
    func shown() {
        isShown = true
        restoreDayProps()
        updateLook()
        restart()
        celebrate()
        greetTheDay()
    }

    /// Snow season (`CatLook`): the panel shows snow on the header (`NotesSnow`).
    var snows: Bool { today.snows }
    /// Midnight to five (`CatLook`): the panel shows stars over the header (`NotesStars`).
    var isLateNight: Bool { today.isLateNight }
    /// What it has on changed (at midnight, at five, as the panel opens).
    var onLookChanged: (() -> Void)?

    /// The day it last said good morning, kept on this Mac across restarts.
    private static let greetedKey = "catGreeted"
    /// Until when it's busy saying good morning (system uptime).
    private var greetingUntil: TimeInterval = 0

    /// The first time the panel opens each day, from five on: a stretch, a
    /// big yawn and a "mrrp". Not on a day it celebrates, which has a show
    /// of its own.
    private func greetTheDay() {
        guard isRunning, !isPortrait, !today.isLateNight, !today.celebrates else { return }
        let date = Calendar.current.dateComponents([.year, .month, .day], from: .now)
        let day = "\(date.year ?? 0)-\(date.month ?? 0)-\(date.day ?? 0)"
        guard UserDefaults.standard.string(forKey: Self.greetedKey) != day else { return }
        UserDefaults.standard.set(day, forKey: Self.greetedKey)
        greetingUntil = ProcessInfo.processInfo.systemUptime + 2.6
        run("good morning") { cat in
            guard await cat.pause(0.35) else { return }
            cat.yawnAndStretch()
            guard await cat.pause(1.6) else { return }
            cat.pop(.mrrp)
        }
    }

    /// What it has on, for the date and time now.
    private func updateLook() {
        today = isPortrait ? CatLook() : CatLook.on(.now)
        instantly {
            santa.isHidden = today.month != .santa
            pumpkin.isHidden = today.month != .pumpkin
            nightcap.isHidden = !today.wearsNightcap
            for (prop, day) in dayProps { prop.isHidden = today.day != day }
        }
        wearCoat()
        updateFace()
        updateLoops()
        // The nightcap comes off at five.
        if !isPortrait, let end = CatLook.lateNightEnds(after: .now) {
            after(end.timeIntervalSinceNow + 1, "late night") { [weak self] in self?.updateLook() }
        }
        onLookChanged?()
    }

    /// Each day's things, shown only on that day.
    private var dayProps: [(CALayer, CatLook.Day)] {
        [(blower, .newYear), (envelope, .lunarNewYear), (lantern, .lunarNewYear), (balloon, .valentine), (frog, .leapDay),
         (butterfly, .spring), (disguise, .aprilFools), (crown, .catDay), (dish, .catDay), (roses, .anniversary),
         (jack, .halloween), (partyHat, .birthday), (cake, .birthday), (present, .christmas), (sparkler, .newYearsEve)]
    }

    /// The layers of the day's things that move.
    private var dayParts: [CALayer] {
        [tailFront, balloon, lantern, lanternGlow, flame, cakeHalo, smoke, jackHalo, jackFace, lid, yarn, frog,
         butterfly, wings, disguise, firecrackers, sparklerHalo]
    }

    /// What was clicked away comes back: the balloon, the candle lit again, the present wrapped.
    private func restoreDayProps() {
        used = []
        instantly {
            balloon.opacity = 1
            flame.isHidden = false
            cakeHalo.isHidden = false
            lid.opacity = 1
            lid.transform = CATransform3DIdentity
            yarn.transform = CATransform3DMakeTranslation(0, -9, 0)
            frog.opacity = 1
            fish.opacity = 1
            flapShut.isHidden = false
            flapOpen.isHidden = true
        }
    }

    /// On a birthday and at Lunar New Year, a celebration each time the panel opens.
    private func celebrate() {
        guard isRunning, today.celebrates else { return }
        run("celebrate") { cat in
            guard await cat.pause(0.35) else { return }
            if cat.today.day == .birthday {
                cat.hop()
                cat.showHappy(for: 2.2)
                cat.fling(16, from: (44, 6), spread: 2.2, speed: 52)
                guard await cat.pause(0.35) else { return }
                cat.pop(.heart, count: 3)
            } else {
                await cat.setOffFirecrackers()
            }
        }
    }

    /// A string of firecrackers drops in to its left and pops from the bottom
    /// up, red paper falling. It startles, then hops, happy.
    private func setOffFirecrackers() async {
        instantly {
            crackers.forEach { $0.opacity = 1 }
            firecrackers.isHidden = false
        }
        play([Self.keyframes("transform.translation.y", [34, 0], at: [0, 1])], on: firecrackers, duration: 0.35, key: "drop")
        guard await pause(0.45) else { return }
        doing.insert(.puffed)
        updatePose(animated: true, duration: 0.2)
        animate(0.2) { fuzz.opacity = 1 }
        for (index, cracker) in crackers.enumerated() {
            instantly { cracker.opacity = 0 }
            let at = (x: index.isMultiple(of: 2) ? CGFloat(-14.4) : -9.6, y: 22 - CGFloat(index / 2) * 4.4)
            fling(4, from: at, spread: 6.3, speed: 32, colors: [0xFFD15C, 0xFFA53C], size: CGSize(width: 1.6, height: 0.7), life: 0.4, gravity: 30)
            fling(3, from: at, spread: 4, speed: 22, colors: [0xD9363E, 0xE2443C], size: CGSize(width: 2.2, height: 1.4), life: 2,
                  gravity: 60, falling: 14)
            guard await pause(0.085) else { return }
        }
        guard await pause(0.1) else { return }
        instantly { firecrackers.isHidden = true }
        doing.remove(.puffed)
        updatePose(animated: true, duration: 0.4)
        animate(0.4) { fuzz.opacity = 0 }
        showHappy(for: 1.5)
        hop()
    }

    /// The panel's flurry started (`NotesSnow`): one flake drifts down in
    /// front of it, past its face to where its paw reaches. It watches the
    /// flake come, bats it away over its back, and is pleased. Not while it
    /// celebrates, which has a show of its own.
    func batAtSnowflake() {
        guard isRunning, today.snows, !today.celebrates, !Self.reduceMotion else { return }
        // After its good morning, if it's saying that.
        let wait = max(0.7, greetingUntil - ProcessInfo.processInfo.systemUptime)
        run("snowflake") { cat in
            guard await cat.pause(wait) else { return }
            await cat.watchAndBat()
        }
    }

    private func watchAndBat() async {
        let fall: Double = 1.9, flight: Double = 0.75
        // From the panel's top edge, swaying less as it nears the paw.
        let from = CGPoint(x: 76, y: -16), to = CGPoint(x: 58, y: 57)
        func falling(_ t: CGFloat) -> CGPoint {
            CGPoint(x: from.x + (to.x - from.x) * t + sin(t * .pi * 2.2) * 7 * (1 - t), y: from.y + (to.y - from.y) * t)
        }
        let light = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
        let flake = NotesSnow.flake(radius: 2.6, light: light, halo: 1.2)
        let down = CAKeyframeAnimation(keyPath: "position")
        down.values = (0...24).map { NSValue(point: CatPen.point(falling(CGFloat($0) / 24).x, falling(CGFloat($0) / 24).y)) }
        down.duration = fall
        down.calculationMode = .cubic
        instantly {
            flake.position = CatPen.point(to.x, to.y)
            fx.addSublayer(flake)
        }
        flake.add(down, forKey: "fall")
        doing.insert(.hunting)
        updatePose(animated: true)
        updateLoops()
        // Its eyes follow it down; the paw goes up to meet it.
        let looks = 6
        for step in 1...looks {
            let spot = falling(CGFloat(step) / CGFloat(looks))
            look(toward: spot)
            let wait = fall / Double(looks) - (step == looks ? 0.2 : 0)
            guard await pause(wait) else { return }
        }
        movePaw(.bat)
        guard await pause(0.2) else { return }
        // Knocked up over its back, falling away as it fades.
        let knocked = CAKeyframeAnimation(keyPath: "position")
        knocked.values = (0...18).map { step in
            let t = CGFloat(step) / 18 * CGFloat(flight)
            return NSValue(point: CatPen.point(to.x + 55 * t, to.y - 110 * t + 75 * t * t))
        }
        knocked.duration = flight
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [1, 1, 0]
        fade.keyTimes = [0, 0.6, 1]
        let away = CAAnimationGroup()
        away.animations = [knocked, fade]
        away.duration = flight
        instantly { flake.opacity = 0 }
        flake.add(away, forKey: "away")
        fling(4, from: (to.x, to.y), spread: 3, speed: 26, colors: [0xFFFFFF], size: CGSize(width: 1.5, height: 1.5),
              life: 0.5, gravity: 60)
        doing.remove(.hunting)
        updatePose(animated: true)
        updateLoops()
        gaze = .zero
        updateGaze(animated: true)
        showHappy(for: 0.9)
        guard await pause(flight + 0.1) else { return }
        instantly { flake.removeFromSuperlayer() }
    }

    /// Changes layers at once, without implicit animation.
    private func instantly(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    /// Changes layers over `duration`, or at once with Reduce Motion.
    private func animate(_ duration: CFTimeInterval, _ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        CATransaction.setDisableActions(Self.reduceMotion)
        change()
        CATransaction.commit()
    }

    /// The panel closed: everything stops, and it's awake when it opens again.
    func hidden() {
        isShown = false
        stop()
    }

    override func viewDidHide() {
        super.viewDidHide()
        stop()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        restart()
    }

    private func restart() {
        guard isRunning else { return }
        restartDozing()
        updateLoops()
        updatePose(animated: false)
    }

    private func stop() {
        pending.values.forEach { $0.cancel() }
        pending.removeAll()
        doing = []
        happyUntil = 0
        quietSince = nil
        pounce.ended()
        stroke.ended()
        purring.stop()
        endChase()
        updateLoops()
        resetProps()
        updatePose(animated: false)
        for part in [whole, body, pawL, pawR, head, earL, earR, tail, pencil, box, rim, groomPaw] + dayParts { part.removeAllAnimations() }
        tailShapes.forEach { $0.removeAllAnimations() }
        fx.sublayers?.forEach { $0.removeFromSuperlayer() }
    }

    /// The things that come and go, put away: box, pencil, raised paw, tail
    /// up, and the day's things back as they were (the blower rolled up, the
    /// disguise on, the firecrackers gone).
    private func resetProps() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        box.opacity = 0
        box.transform = CATransform3DMakeScale(1, 0.3, 1)
        inBox.mask = nil
        rim.transform = CATransform3DMakeScale(1, 0.3, 1)
        pencil.opacity = 0
        pencil.transform = CATransform3DIdentity
        groomPaw.opacity = 0
        groomPaw.transform = CATransform3DIdentity
        pawL.opacity = 1
        pawR.opacity = 1
        pawsFront.opacity = 0
        fuzz.opacity = 0
        setTail(puffed: false)
        tailShapes.forEach { $0.path = Self.tailUp }
        blowerRolled.isHidden = false
        blowerOut.isHidden = true
        disguise.opacity = 1
        disguise.transform = CATransform3DIdentity
        smoke.opacity = 0
        tailFront.opacity = 1
        lanternGlow.opacity = 0.18
        firecrackers.isHidden = true
        crackers.forEach { $0.opacity = 1 }
        CATransaction.commit()
    }

    // MARK: Reactions

    func react(_ reaction: Reaction) {
        guard isRunning else { return }
        stopIdleMove()
        wake(yawning: false)
        switch reaction {
        case .newNote:
            hopIntoBox()
        case .ticked(let allDone, let longList):
            if allDone {
                beHappy(for: longList ? 3 : 2.4, hearts: longList ? 5 : 3)
                if longList { hop() }
            } else {
                movePaw(.pat)
                pop(.spark)
            }
        case .pinned:
            doing.insert(.proud)
            updatePose(animated: true)
            after(0.35, "slow blink") { [weak self] in
                self?.doing.insert(.slowBlinking)
                self?.after(0.7, "slow blink open") { [weak self] in self?.doing.remove(.slowBlinking) }
            }
            after(1.5, "proud") { [weak self] in self?.doing.remove(.proud); self?.updatePose(animated: true) }
        case .trashed:
            movePaw(.swat)
            after(0.23, "innocent") { [weak self] in self?.lookInnocent(for: 2.2) }
        case .shelfDrop, .noteMoved:
            nod()
        case .dragOut:
            movePaw(.wave)
        }
    }

    /// Looks away, as if nothing happened.
    private func lookInnocent(for seconds: Double) {
        doing.insert(.innocent)
        updatePose(animated: true)
        after(seconds, "innocent end") { [weak self] in
            self?.doing.remove(.innocent)
            self?.updatePose(animated: true)
        }
    }

    /// A key typed in the note; `caret` is where the text cursor is on screen.
    func typed(caret: NSRect?) {
        guard isRunning else { return }
        stopIdleMove()
        wake()
        twitch()
        if let caret, caret.width.isFinite, caret != .zero { look(at: NSPoint(x: caret.midX, y: caret.midY)) }
        if pace.key(at: ProcessInfo.processInfo.systemUptime) { movePaw(.bat) }
    }

    private func pet() {
        guard isRunning else { return }
        guard !doing.contains(.asleep) else { return wake() }
        stopIdleMove()
        stopDozing()
        restartDozing()
        // No kneading in the box: its paws are out of sight.
        if petStreak.pet(at: ProcessInfo.processInfo.systemUptime), !doing.contains(.boxed) {
            knead()
        } else if !petForTheDay() {
            beHappy(for: 1.9, hearts: 2)
        }
    }

    /// Petting does the day's own thing, if it has one: a toot on the blower,
    /// the butterfly fluttering off, the disguise slipping, a black cat's slow
    /// blink, or late at night a big yawn. False if there's nothing.
    private func petForTheDay() -> Bool {
        switch today.day {
        case .newYear: toot()
        case .spring: flutter()
        case .aprilFools: slipDisguise()
        case .friday13: slowBlink()
        default:
            guard today.isLateNight else { return false }
            bigYawn()
        }
        return true
    }

    private func toot() {
        instantly {
            blowerRolled.isHidden = true
            blowerOut.isHidden = false
        }
        showHappy(for: 0.8)
        drift("♪", color: 0x7F77DD, size: 9, from: [(3, 44, -6, -16)], life: 1.2)
        fling(8, from: (5, 50), spread: 1.8, speed: 38)
        after(0.75, "toot") { [weak self] in
            self?.instantly {
                self?.blowerRolled.isHidden = false
                self?.blowerOut.isHidden = true
            }
        }
    }

    /// The butterfly flutters off and back, and it watches, wide-eyed.
    private func flutter() {
        let times: [NSNumber] = [0, 0.2, 0.4, 0.6, 0.8, 1]
        play([Self.keyframes("transform.translation.x", [0, -16, -30, -12, 6, 0], at: times),
              Self.keyframes("transform.translation.y", [0, 12, -4, -10, 8, 0], at: times)],
             on: butterfly, duration: 2.2, key: "flutter")
        doing.insert(.startled)
        after(2.25, "flutter") { [weak self] in
            self?.doing.remove(.startled)
            self?.showHappy(for: 0.9)
        }
    }

    /// The disguise slips off for a moment.
    private func slipDisguise() {
        animate(0.4) {
            disguise.opacity = 0
            if !Self.reduceMotion { disguise.transform = CATransform3DMakeTranslation(0, 8, 0) }
        }
        showHappy(for: 1)
        after(1.2, "disguise") { [weak self] in
            self?.animate(0.4) {
                self?.disguise.opacity = 1
                self?.disguise.transform = CATransform3DIdentity
            }
        }
    }

    private func slowBlink() {
        doing.insert(.slowBlinking)
        after(0.9, "slow blink open") { [weak self] in self?.doing.remove(.slowBlinking) }
    }

    private func bigYawn() {
        doing.insert(.yawning)
        updatePose(animated: true, duration: 0.4)
        after(1.3, "big yawn") { [weak self] in
            self?.doing.remove(.yawning)
            self?.updatePose(animated: true)
        }
    }

    private func beHappy(for seconds: Double, hearts: Int) {
        showHappy(for: seconds)
        purr(for: seconds * 0.7)
        pop(.heart, count: hearts)
        after(0.3, "purr word") { [weak self] in self?.pop(.purr) }
    }

    /// Happy eyes for `seconds`, or for as long as something else already wants them.
    private func showHappy(for seconds: Double) {
        let now = ProcessInfo.processInfo.systemUptime
        happyUntil = max(happyUntil, now + seconds)
        doing.insert(.happy)
        after(happyUntil - now, "happy") { [weak self] in self?.doing.remove(.happy) }
    }

    /// Wakes it if it's asleep or dozing off. Woken gently (typing, hovering,
    /// petting, an arrival) it yawns and stretches; woken by something you
    /// did with a note or shelf it just gets up.
    private func wake(yawning: Bool = true) {
        guard isRunning else { return }
        stopDozing()
        if doing.contains(.asleep) {
            // In one go, so its eyes don't open for a moment before the yawn.
            doing = doing.subtracting(.asleep).union(yawning ? [.yawning, .stretching] : [])
            moveTail(through: [Self.tailDown, Self.tailUp], duration: 0.9)
            setTailProps(up: true)
            updateLoops()
            if yawning {
                yawnAndStretch()
            } else {
                updatePose(animated: true)
                hop()
            }
        }
        restartDozing()
    }

    /// Something happened: it dozes off after a while of nothing more, and
    /// somewhere along the way does one idle move. Not while it listens to
    /// Read Aloud: the quiet spell starts when the reading stops. Typing and
    /// drags call this many times a second, and starting over once a second
    /// is plenty.
    private func restartDozing() {
        guard !Self.isListening, !isPortrait else {
            pending["doze"]?.cancel()
            pending["idle"]?.cancel()
            quietSince = nil
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if let quietSince, now - quietSince < 1 { return }
        quietSince = now
        after(CatIdle.dozeAfter, "doze") { [weak self] in self?.dozeOff() }
        after(CatIdle.moment(), "idle") { [weak self] in self?.idleMove() }
    }

    /// Chin on paws, eyelids drooping, then asleep.
    private func dozeOff() {
        run("doze") { cat in
            guard !cat.doing.contains(.asleep), cat.chase == nil else { return }
            cat.stopIdleMove()
            cat.doing.insert(.chinDown)
            cat.setChinPaws(true)
            cat.updatePose(animated: true, duration: 0.8)
            guard await cat.pause(0.7) else { return }
            cat.doing.insert(.drowsy)
            guard await cat.pause(1.2) else { return }
            cat.doing.subtract([.drowsy, .chinDown])
            cat.setChinPaws(false)
            cat.fallAsleep()
        }
    }

    /// Stops dozing off, if it had started to.
    private func stopDozing() {
        guard !doing.isDisjoint(with: [.chinDown, .drowsy]) else { return }
        pending["doze"]?.cancel()
        doing.subtract([.chinDown, .drowsy])
        setChinPaws(false)
        updatePose(animated: true)
    }

    private func setChinPaws(_ on: Bool) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.2)
        CATransaction.setDisableActions(Self.reduceMotion)
        pawsFront.opacity = on ? 1 : 0
        pawL.opacity = on ? 0 : 1
        pawR.opacity = on || doing.contains(.grooming) ? 0 : 1
        CATransaction.commit()
    }

    private func fallAsleep() {
        guard isRunning else { return }
        doing = doing.subtracting([.happy, .proud, .innocent]).union(.asleep)
        happyUntil = 0
        updatePose(animated: true)
        updateLoops()
        // Its tail down onto the ledge, then round behind it until the tip curls up by its front paw.
        moveTail(through: [Self.tailDown, Self.tailTucked], duration: 1.65)
        setTailProps(up: false)
    }

    /// A balloon or lantern on the tail goes while the tail is down, and comes back once it's up.
    private func setTailProps(up: Bool) {
        after(up ? 0.9 : 0, "tail props") { [weak self] in
            self?.animate(0.3) { self?.tailFront.opacity = up ? 1 : 0 }
        }
    }

    private func listeningChanged() {
        guard isRunning else { return }
        // Awake while it listens (`restartDozing` holds off dozing), then a
        // quiet spell from when the reading stops.
        if Self.isListening {
            stopIdleMove()
            wake()
        } else {
            restartDozing()
        }
        updatePose(animated: true)
        updateLoops()
    }

    // MARK: Faces and poses

    /// Eyes wide while it's startled or watching a drag.
    private var eyeScale: CGFloat { doing.isDisjoint(with: .alert) ? 1 : 1.18 }

    /// Which eyes and mouth show. Kept with Reduce Motion.
    private func updateFace() {
        let shut = !doing.isDisjoint(with: [.asleep, .slowBlinking, .yawning, .grooming])
        let happy = !doing.isDisjoint(with: [.happy, .stroked]) && !shut
        let mouthBusy = !doing.isDisjoint(with: [.yawning, .licking])
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        openEyes.forEach { $0.isHidden = shut || happy }
        happyEyes.forEach { $0.isHidden = !happy }
        shutEyes.forEach { $0.isHidden = !shut }
        // Sleepy eyes dozing off, and late at night unless something's going on.
        let sleepy = doing.contains(.drowsy) || (today.isLateNight && !happy && doing.isDisjoint(with: .alert))
        lids.forEach { $0.isHidden = !sleepy || shut }
        blushes.forEach { $0.isHidden = doing.isDisjoint(with: [.happy, .stroked]) }
        openEyes.forEach { $0.transform = CATransform3DMakeScale(eyeScale, eyeScale, 1) }
        yawnMouth.isHidden = !doing.contains(.yawning)
        tongue.isHidden = !doing.contains(.licking) || doing.contains(.yawning)
        openMouth.isHidden = !doing.contains(.sayingMrrp) || mouthBusy
        flatMouth.isHidden = doing.isDisjoint(with: [.innocent, .staring]) || doing.contains(.sayingMrrp) || mouthBusy
        smile.isHidden = !openMouth.isHidden || !flatMouth.isHidden || mouthBusy
        CATransaction.commit()
        updateGaze(animated: false)
    }

    /// Head, ears, body and paws for what it's doing. Still with Reduce Motion.
    private func updatePose(animated: Bool, duration: CFTimeInterval = 0.25) {
        var headPose = CATransform3DIdentity
        var wholePose = CATransform3DIdentity
        var bodyPose = CATransform3DIdentity
        var pawShift: CGFloat = 0
        var earTurn: CGFloat = 0  // degrees, outward
        var earsUp = false
        if !Self.reduceMotion {
            if doing.contains(.asleep) {
                headPose = Self.pose(y: -4, degrees: -5)
                earTurn = 9
            } else if doing.contains(.chinDown) {
                headPose = Self.pose(y: -7, degrees: -3)
                earTurn = 9
            } else if doing.contains(.grooming) {
                headPose = Self.pose(x: 3, y: -6, degrees: -10)
            } else if doing.contains(.stretching) {
                headPose = Self.pose(x: -3, y: 2, degrees: 9)
            } else if doing.contains(.leaping) {
                headPose = Self.pose(x: -3, y: 3, degrees: -4)
                pawShift = -9
                earTurn = 8
            } else if doing.contains(.hunting) {
                headPose = Self.pose(y: -3)
                earTurn = -6
            } else if doing.contains(.stroked) {
                headPose = Self.pose(x: 2 * lean, y: 2, degrees: -8 * lean)
                earTurn = 7
            } else if doing.contains(.proud) {
                headPose = CATransform3DScale(CATransform3DMakeTranslation(0, 4, 0), 1.05, 1.05, 1)
            } else if doing.contains(.innocent) {
                headPose = CATransform3DMakeRotation(CatPen.radians(-7), 0, 0, 1)
            }
            if doing.contains(.yawning) { earTurn = 14 }
            if doing.contains(.puffed) { earTurn = 24 }
            earsUp = Self.isListening && !doing.contains(.asleep) && earTurn == 0
            if doing.contains(.stretching) {
                pawShift = -11
                bodyPose = CATransform3DScale(CATransform3DMakeTranslation(-2.3, 0, 0), 1.05, 1, 1)
            }
            if doing.contains(.puffed) {
                wholePose = CATransform3DMakeScale(1.08, 1.08, 1)
            } else if doing.contains(.boxed) {
                wholePose = CATransform3DMakeTranslation(0, -7, 0)
            }
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? duration : 0)
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.3, 0.7, 0.4, 1))
        head.transform = headPose
        whole.transform = wholePose
        body.transform = bodyPose
        pawL.transform = CATransform3DMakeTranslation(pawShift, 0, 0)
        pawR.transform = CATransform3DMakeTranslation(pawShift, 0, 0)
        if earsUp {
            earL.transform = CATransform3DScale(CATransform3DMakeRotation(CatPen.radians(6), 0, 0, 1), 1, 1.1, 1)
            earR.transform = CATransform3DScale(CATransform3DMakeRotation(CatPen.radians(-6), 0, 0, 1), 1, 1.1, 1)
        } else {
            earL.transform = CATransform3DMakeRotation(CatPen.radians(earTurn), 0, 0, 1)
            earR.transform = CATransform3DMakeRotation(CatPen.radians(-earTurn), 0, 0, 1)
        }
        CATransaction.commit()
        updateGaze(animated: animated)
    }

    /// Moved by `x`, `y` (grid points, y up) and turned `degrees` (counterclockwise).
    private static func pose(x: CGFloat = 0, y: CGFloat = 0, degrees: CGFloat = 0) -> CATransform3D {
        CATransform3DRotate(CATransform3DMakeTranslation(x, y, 0), CatPen.radians(degrees), 0, 0, 1)
    }

    /// Looks toward `point` on screen, a couple of grid points at most.
    private func look(at point: NSPoint) {
        guard let center = onScreen(eyes: true) else { return }
        let dx = point.x - center.x, dy = point.y - center.y
        let distance = max(hypot(dx, dy), 1)
        let reach = min(1, distance / 120)
        gaze = CGPoint(x: dx / distance * 2 * reach * facing, y: dy / distance * 1.6 * reach)
        updateGaze(animated: true)
    }

    /// Looks toward `point` on the drawing's grid (y down), as far as its
    /// eyes go when it's a little way off.
    private func look(toward point: CGPoint) {
        guard let eye = openEyes.first else { return }
        let target = CatPen.point(point.x, point.y)
        let dx = target.x - eye.position.x, dy = target.y - eye.position.y
        let distance = max(hypot(dx, dy), 1)
        let reach = min(1, distance / 30)
        gaze = CGPoint(x: dx / distance * 2 * reach, y: dy / distance * 1.6 * reach)
        updateGaze(animated: true)
    }

    /// Where its eyes (or the middle of its head) are on screen.
    private func onScreen(eyes: Bool) -> NSPoint? {
        guard let window, let eye = openEyes.first else { return nil }
        let grid = eyes ? eye.position : CatPen.point(41, 40)
        // Where it is along the header, and which way round, after the red dot.
        let middle = CatPen.grid.width / 2
        let x = middle + (grid.x - middle) * facing + (chase?.x ?? 0), y = grid.y + (chase?.height ?? 0)
        let inView = CGPoint(x: art.position.x + x * art.affineTransform().a, y: art.position.y + y * art.affineTransform().d)
        return window.convertPoint(toScreen: convert(inView, to: nil))
    }

    private func updateGaze(animated: Bool) {
        let offset = doing.contains(.innocent) ? CGPoint(x: 2.6, y: 1.4)
            : doing.contains(.staring) ? .zero
            : doing.contains(.drowsy) ? CGPoint(x: 0, y: -1) : gaze
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.15)
        CATransaction.setDisableActions(!animated || Self.reduceMotion)
        looks.forEach { $0.transform = CATransform3DMakeTranslation(offset.x, offset.y, 0) }
        CATransaction.commit()
    }

    /// The tail through `paths` in turn, ending on the last; straight there with Reduce Motion.
    private func moveTail(through paths: [CGPath], duration: CFTimeInterval) {
        guard let last = paths.last else { return }
        for layer in tailShapes {
            if isRunning, !Self.reduceMotion, let from = layer.presentation()?.path ?? layer.path {
                let move = CAKeyframeAnimation(keyPath: "path")
                move.values = [from] + paths
                if paths.count == 2 { move.keyTimes = [0, 0.4, 1] }
                move.duration = duration
                move.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: paths.count)
                layer.add(move, forKey: "tail shape")
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.path = last
            CATransaction.commit()
        }
    }

    /// A bottle-brush tail when puffed up.
    private func setTail(puffed: Bool) {
        guard tailShapes.count == 2 else { return }
        tailShapes[0].lineWidth = puffed ? 18 : 9.4
        tailShapes[0].lineDashPattern = puffed ? [1.8, 1.5] : nil
        tailShapes[0].lineCap = puffed ? .butt : .round
        tailShapes[1].lineWidth = puffed ? 12 : 7
    }

    // MARK: Moves (none with Reduce Motion)

    private enum PawMove { case bat, pat, swat, wave }

    private func movePaw(_ move: PawMove) {
        let times: [NSNumber], x: [CGFloat], y: [CGFloat], degrees: [CGFloat], duration: CFTimeInterval
        switch move {
        case .bat:
            (times, duration) = ([0, 0.45, 1], 0.45)
            (x, y, degrees) = ([0, 5, 0], [0, 11, 0], [0, 28, 0])
        case .pat:
            (times, duration) = ([0, 0.25, 0.45, 0.65, 0.85, 1], 0.6)
            (x, y, degrees) = ([0, 2, 3, 2, 3, 0], [0, 9, 0, 6, 0, 0], [0, 12, 0, 8, 0, 0])
        case .swat:
            (times, duration) = ([0, 0.3, 0.58, 1], 0.55)
            (x, y, degrees) = ([0, 4, -18, 0], [0, 10, 6, 0], [0, -22, 36, 0])
        case .wave:
            // Up, a little wave side to side, and down: bye-bye.
            (times, duration) = ([0, 0.2, 0.38, 0.56, 0.74, 1], 1.1)
            (x, y, degrees) = ([0, 3, 3, 3, 3, 0], [0, 12, 12, 12, 12, 0], [0, 18, 38, 14, 36, 0])
        }
        play([Self.keyframes("transform.translation.x", x, at: times),
              Self.keyframes("transform.translation.y", y, at: times),
              Self.keyframes("transform.rotation.z", degrees.map(CatPen.radians), at: times)],
             on: pawR, duration: duration, key: "paw")
    }

    private func hop() {
        play([Self.keyframes("transform.translation.y", [0, 8, 0, 2, 0], at: [0, 0.35, 0.62, 0.8, 1])],
             on: whole, duration: 0.55, key: "hop")
        let perk: [NSNumber] = [0, 0.2, 0.7, 1]
        play([Self.keyframes("transform.rotation.z", [0, 8, 8, 0].map(CatPen.radians), at: perk)], on: earL, duration: 0.55, key: "perk")
        play([Self.keyframes("transform.rotation.z", [0, -8, -8, 0].map(CatPen.radians), at: perk)], on: earR, duration: 0.55, key: "perk")
    }

    private func twitch() {
        play([Self.keyframes("transform.rotation.z", [0, 9, 0].map(CatPen.radians), at: [0, 0.4, 1])], on: earL, duration: 0.25, key: "twitch")
    }

    /// A couple of nods, with happy eyes: that'll do.
    private func nod() {
        play([Self.keyframes("transform.translation.y", [0, -3, 0, -2.5, 0], at: [0, 0.25, 0.5, 0.75, 1])],
             on: head, duration: 0.7, key: "nod")
        showHappy(for: 0.9)
    }

    private func purr(for seconds: Double) {
        let purr = Self.keyframes("transform.translation.x", [0, 0.6, 0], at: [0, 0.5, 1])
        purr.duration = 0.12
        purr.repeatCount = Float(seconds / 0.12)
        play([purr], on: body, duration: 0.12, key: "purr", repeating: true)
    }

    private func blink() {
        guard doing.isDisjoint(with: .notBlinking) else { return }
        // From the eyes' height as they are: wide open, say.
        let height = eyeScale
        for eye in openEyes {
            let blink = CAKeyframeAnimation(keyPath: "transform.scale.y")
            blink.values = [height, height * 0.1, height]
            blink.keyTimes = [0, 0.5, 1]
            blink.duration = 0.13
            eye.add(blink, forKey: "blink")
        }
    }

    /// Woken up: a big yawn with its ears back, front paws sliding out.
    private func yawnAndStretch() {
        doing.formUnion([.yawning, .stretching])
        updatePose(animated: true, duration: 0.5)
        run("yawn") { cat in
            guard await cat.pause(1.3) else { return }
            cat.doing.remove(.yawning)
            cat.updatePose(animated: true)
            guard await cat.pause(0.15) else { return }
            cat.doing.remove(.stretching)
            cat.updatePose(animated: true, duration: 0.45)
            guard await cat.pause(0.6) else { return }
            cat.blink()
        }
    }

    /// Petted again and again: left paw, right paw, purring with happy eyes.
    private func knead() {
        // Six steps 0.32 s apart, and a moment after.
        showHappy(for: 2.2)
        run("knead") { cat in
            cat.purr(for: 2)
            cat.pop(.purr)
            for step in 0..<6 {
                cat.play([Self.keyframes("transform.translation.y", [0, 4, 4, 0], at: [0, 0.3, 0.7, 1])],
                         on: step.isMultiple(of: 2) ? cat.pawL : cat.pawR, duration: 0.3, key: "knead")
                if step == 1 || step == 4 { cat.pop(.heart) }
                guard await cat.pause(0.32) else { return }
            }
        }
    }

    /// A big batch arrived: a startled hop, fur and tail on end, then it settles.
    private func puffUp() {
        guard isRunning else { return }
        stopIdleMove()
        wake(yawning: false)
        // Startled out of a yawn (the first of the batch woke it).
        pending["yawn"]?.cancel()
        doing.subtract([.yawning, .stretching])
        run("puff") { cat in
            cat.doing.formUnion([.puffed, .sayingMrrp])
            cat.updatePose(animated: true, duration: 0.2)
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.2)
            CATransaction.setDisableActions(Self.reduceMotion)
            cat.fuzz.opacity = 1
            cat.setTail(puffed: true)
            CATransaction.commit()
            cat.hop()
            cat.pop(.bang)
            guard await cat.pause(1.1) else { return }
            cat.doing.subtract([.puffed, .sayingMrrp])
            cat.updatePose(animated: true, duration: 0.5)
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.5)
            CATransaction.setDisableActions(Self.reduceMotion)
            cat.fuzz.opacity = 0
            cat.setTail(puffed: false)
            CATransaction.commit()
            guard await cat.pause(0.6) else { return }
            cat.blink()
        }
    }

    /// A new note: it hops into a note-shaped box for a moment, pleased. What's
    /// below the rim is inside the box, out of sight, its tail tucked in too.
    private func hopIntoBox() {
        endChase()
        run("box") { cat in
            cat.doing.insert(.boxed)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            cat.rim.transform = cat.box.transform
            cat.inBox.mask = cat.rim
            CATransaction.commit()
            cat.moveTail(through: [Self.tailInBox], duration: 0.3)
            cat.setTailProps(up: false)
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.3)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.3, 1.4, 0.5, 1))
            CATransaction.setDisableActions(Self.reduceMotion)
            cat.box.opacity = 1
            cat.box.transform = CATransform3DIdentity
            cat.rim.transform = CATransform3DIdentity
            cat.boxPaws(hidden: true)
            CATransaction.commit()
            cat.updatePose(animated: true, duration: 0.3)
            cat.hop()
            guard await cat.pause(0.4) else { return }
            cat.showHappy(for: 1.6)
            cat.pop(.note)
            guard await cat.pause(1.9) else { return }
            await cat.climbOut()
        }
    }

    private func climbOut() async {
        doing.remove(.boxed)
        updatePose(animated: true, duration: 0.3)
        moveTail(through: [Self.tailUp], duration: 0.3)
        setTailProps(up: true)
        animate(0.25) {
            box.opacity = 0
            box.transform = CATransform3DMakeScale(1, 0.3, 1)
            // The cut-off sweeps down past its paws as it climbs out.
            rim.transform = CATransform3DMakeTranslation(0, -30, 0)
            boxPaws(hidden: false)
        }
        guard await pause(0.3) else { return }
        instantly { inBox.mask = nil }
    }

    /// Waiting to be adopted: in the box, awake, until `hopOut`.
    func sitInBox() {
        doing.insert(.boxed)
        instantly {
            box.opacity = 1
            box.transform = CATransform3DIdentity
            rim.transform = CATransform3DIdentity
            inBox.mask = rim
            tailShapes.forEach { $0.path = Self.tailInBox }
            boxPaws(hidden: true)
        }
        updatePose(animated: false)
    }

    /// Adopted: out of the box, happy.
    func hopOut() {
        run("box") { cat in
            cat.beHappy(for: 1.8, hearts: 3)
            cat.hop()
            await cat.climbOut()
        }
    }

    /// In the box its paws are inside it, out of sight.
    private func boxPaws(hidden: Bool) {
        pawL.opacity = hidden || doing.contains(.chinDown) ? 0 : 1
        pawR.opacity = hidden || !doing.isDisjoint(with: [.chinDown, .grooming]) ? 0 : 1
    }

    // MARK: Idle moves: once in a quiet spell

    private func idleMove() {
        guard isRunning, !Self.reduceMotion, chase == nil, doing.isDisjoint(with: .busy) else { return }
        // Not the pencil with something beside its paws: it would roll behind it.
        let besidePaws = ground.sublayers?.contains { !$0.isHidden } ?? false
        Bool.random() && !besidePaws ? playWithPencil() : groom()
    }

    /// A paw up a little, its head down to it, a few licks.
    private func groom() {
        run("idle move") { cat in
            cat.doing.insert(.grooming)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            cat.groomPaw.transform = CATransform3DMakeTranslation(0, -9, 0)
            CATransaction.commit()
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.25)
            cat.groomPaw.opacity = 1
            cat.groomPaw.transform = CATransform3DIdentity
            cat.pawR.opacity = 0
            CATransaction.commit()
            cat.updatePose(animated: true, duration: 0.35)
            guard await cat.pause(0.45) else { return }
            for lick in 0..<4 {
                if lick == 3 { guard await cat.pause(0.15) else { return } }
                cat.lick(true)
                guard await cat.pause(0.19) else { return }
                cat.lick(false)
                guard await cat.pause(0.17) else { return }
            }
            guard await cat.pause(0.2) else { return }
            cat.endGrooming()
            guard await cat.pause(0.35) else { return }
            cat.blink()
        }
    }

    private func lick(_ on: Bool) {
        if on { doing.insert(.licking) } else { doing.remove(.licking) }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.15)
        groomPaw.transform = on ? CATransform3DMakeTranslation(-0.6, 1.8, 0) : CATransform3DIdentity
        CATransaction.commit()
    }

    private func endGrooming() {
        doing.subtract([.grooming, .licking])
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.2)
        groomPaw.opacity = 0
        groomPaw.transform = CATransform3DMakeTranslation(0, -9, 0)
        pawR.opacity = doing.contains(.chinDown) ? 0 : 1
        CATransaction.commit()
        updatePose(animated: true, duration: 0.35)
    }

    /// Pats a pencil along the header until it falls off, then looks at you.
    private func playWithPencil() {
        run("idle move") { cat in
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            cat.pencil.transform = CATransform3DIdentity
            CATransaction.commit()
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.3)
            cat.pencil.opacity = 1
            CATransaction.commit()
            cat.gaze = CGPoint(x: -1.8, y: -1)
            cat.updateGaze(animated: true)
            guard await cat.pause(0.5) else { return }
            for push in 1...3 {
                cat.play([Self.keyframes("transform.translation.x", [0, -4, 0], at: [0, 0.5, 1]),
                          Self.keyframes("transform.translation.y", [0, 8, 0], at: [0, 0.5, 1])],
                         on: cat.pawL, duration: 0.3, key: "pat")
                guard await cat.pause(0.15) else { return }
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.22)
                cat.pencil.transform = CATransform3DMakeTranslation(CGFloat(-8 * push), 0, 0)
                CATransaction.commit()
                guard await cat.pause(0.45) else { return }
            }
            // Over the edge it goes.
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.6)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeIn))
            cat.pencil.transform = CATransform3DRotate(CATransform3DMakeTranslation(-30, -34, 0), CatPen.radians(80), 0, 0, 1)
            cat.pencil.opacity = 0
            CATransaction.commit()
            guard await cat.pause(0.7) else { return }
            cat.gaze = .zero
            cat.doing.insert(.staring)
            guard await cat.pause(0.7) else { return }
            cat.doing.insert(.slowBlinking)
            guard await cat.pause(0.5) else { return }
            cat.doing.remove(.slowBlinking)
            guard await cat.pause(0.7) else { return }
            cat.doing.remove(.staring)
        }
    }

    /// Something else happened: an idle move in progress stops and tidies up.
    private func stopIdleMove() {
        pending["idle move"]?.cancel()
        pending["idle move"] = nil
        if !doing.isDisjoint(with: [.grooming, .licking]) { endGrooming() }
        if pencil.opacity > 0 || doing.contains(.staring) {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.2)
            pencil.opacity = 0
            CATransaction.commit()
            doing.subtract([.staring, .slowBlinking])
        }
    }

    // MARK: Watching a drag

    /// A note being dragged up or down the list is at `point` on screen: its
    /// eyes follow it. No crouch: it's watching, not hunting.
    func watchNote(at point: NSPoint) {
        guard isRunning else { return }
        guard !doing.contains(.asleep) else { return wake(yawning: false) }
        stopIdleMove()
        stopDozing()
        restartDozing()
        look(at: point)
    }

    private func dragMoved(to point: NSPoint) {
        guard isRunning, let window, window.frame.contains(point) else { return }
        guard !doing.contains(.asleep) else { return wake(yawning: false) }
        stopIdleMove()
        stopDozing()
        restartDozing()
        if !doing.contains(.hunting) {
            doing.insert(.hunting)
            updatePose(animated: true)
            updateLoops()
        }
        look(at: point)
        if let middle = onScreen(eyes: false),
           pounce.moved(distance: hypot(point.x - middle.x, point.y - middle.y), reach: bounds.height * 1.6) {
            hop()
            movePaw(.bat)
        }
        after(0.45, "hunt end") { [weak self] in self?.endHunt() }
    }

    private func endHunt() {
        pounce.ended()
        guard doing.contains(.hunting) else { return }
        doing.remove(.hunting)
        updatePose(animated: true)
        updateLoops()
    }

    // MARK: Stroking

    /// Where the pointer strokes it: its head and back.
    private static let strokable = CGRect(x: 10, y: 6, width: 102, height: 68)

    /// The pointer moved to `point` on the grid. Run along its back, it leans
    /// in and purrs.
    private func pointerMoved(to point: CGPoint) {
        guard Self.strokable.contains(point), chase == nil, doing.isDisjoint(with: [.boxed, .hunting, .puffed]) else { return endStroke() }
        let now = ProcessInfo.processInfo.systemUptime
        guard stroke.moved(x: point.x, y: point.y, at: now) else { return }
        // In steps, so its head isn't set going again at every move.
        let toward = (min(1, max(-1, (point.x - 41) / 50)) * 4).rounded() / 4
        if !doing.contains(.stroked) {
            stopIdleMove()
            stopDozing()
            pending["yawn"]?.cancel()
            doing.subtract([.yawning, .stretching])
            doing.insert(.stroked)
            lean = toward
            updatePose(animated: true)
            updateLoops()
            pop(.purr)
        } else if toward != lean {
            lean = toward
            updatePose(animated: true)
        }
        restartDozing()
        purring.stroke()
        after(CatStroke.pause, "stroke") { [weak self] in self?.endStroke() }
    }

    /// The pointer stopped, or left it: content for a moment more.
    private func endStroke() {
        stroke.ended()
        purring.stop()
        guard doing.contains(.stroked) else { return }
        pending["stroke"]?.cancel()
        showHappy(for: 0.9)
        doing.remove(.stroked)
        updatePose(animated: true)
        updateLoops()
    }

    // MARK: The red dot

    /// 1 facing left, as it lies at home; -1 facing right.
    private var facing: CGFloat { chase?.facesRight == true ? -1 : 1 }

    /// The red dot is at `point` on screen, and there are `room` points to its
    /// left to chase it in. With Reduce Motion it only watches.
    func dotMoved(to point: NSPoint, room: CGFloat) {
        guard isRunning, !doing.contains(.boxed), let window else { return }
        if chase == nil {
            stopIdleMove()
            wake(yawning: false)
            endStroke()
            pending["yawn"]?.cancel()
            pending["innocent end"]?.cancel()
            doing.subtract([.yawning, .stretching, .innocent])
            chase = CatChase(room: room / max(art.affineTransform().a, 0.01))
            hasLeapt = false
            chaseChanged(from: .home)
        }
        restartDozing()
        dot = point
        look(at: point)
        let spot = gridPoint(convert(window.convertPoint(fromScreen: point), from: nil))
        let phase = chase?.phase
        chase?.dot(atX: spot.x, y: CatPen.grid.height - spot.y)
        if let phase, phase != chase?.phase { chaseChanged(from: phase) }
        guard !Self.reduceMotion, chaseLink == nil, let screen = window.screen ?? NSScreen.main else { return }
        let link = screen.displayLink(target: self, selector: #selector(chaseStep(_:)))
        link.add(to: .main, forMode: .common)
        chaseLink = link
        chaseFrame = nil
    }

    /// Let go: where did it go? Then home.
    func dotWentOut() {
        dot = nil
        guard let phase = chase?.phase else { return }
        guard !Self.reduceMotion else { return endChase() }
        chase?.dotWentOut()
        if phase != chase?.phase { chaseChanged(from: phase) }
    }

    @objc private func chaseStep(_ link: CADisplayLink) {
        let seconds = chaseFrame.map { min(max(link.timestamp - $0, 0.001), 0.05) } ?? 1.0 / 60
        chaseFrame = link.timestamp
        advanceChase(by: seconds)
    }

    private func advanceChase(by seconds: Double) {
        guard isRunning, let before = chase else { return endChase() }
        chase?.advance(by: seconds)
        guard let now = chase else { return }
        instantly { place(now) }
        if now.phase != before.phase { chaseChanged(from: before.phase) }
        if let dot, now.x != before.x || now.facesRight != before.facesRight { look(at: dot) }
    }

    /// Puts it where the chase has it. What's beside its paws stays at home,
    /// October's pumpkin too, though it's drawn among the cat's own parts.
    private func place(_ chase: CatChase) {
        let flip: CGFloat = chase.facesRight ? -1 : 1
        inBox.transform = CATransform3DScale(CATransform3DMakeTranslation(chase.x, chase.height, 0), flip, 1, 1)
        // Undone about its own pivot, which is off to one side of the middle the cat turns about.
        let aside = CatPen.grid.width / 2 - pumpkin.position.x
        let back = CATransform3DMakeTranslation(aside - flip * (chase.x + aside), -chase.height, 0)
        pumpkin.transform = CATransform3DScale(back, flip, 1, 1)
    }

    private func chaseChanged(from before: CatChase.Phase) {
        guard let phase = chase?.phase else { return }
        doing.subtract([.hunting, .leaping])
        switch phase {
        case .stalking, .crouching:
            pending["puzzled"]?.cancel()
            doing.insert(.hunting)
        case .leaping:
            hasLeapt = true
            doing.insert(.leaping)
        case .landed:
            doing.insert(.hunting)
            movePaw(before == .leaping ? .swat : .pat)
        case .puzzled:
            pop(.huh)
            run("puzzled") { cat in
                for side in [CGFloat(-2), 2] {
                    cat.gaze = CGPoint(x: side, y: 0)
                    cat.updateGaze(animated: true)
                    guard await cat.pause(0.45) else { return }
                }
            }
        case .trotting:
            gaze = CGPoint(x: -1.4, y: 0)
        case .home:
            endChase()
            if hasLeapt { lookInnocent(for: 1.6) }
            return
        }
        updatePose(animated: true, duration: phase == .leaping ? 0.12 : 0.25)
        updateLoops()
    }

    /// Back at home, or put there at once: the panel closed, or a note's box is waiting.
    private func endChase() {
        chaseLink?.invalidate()
        chaseLink = nil
        dot = nil
        guard chase != nil else { return }
        chase = nil
        pending["puzzled"]?.cancel()
        instantly {
            inBox.transform = CATransform3DIdentity
            pumpkin.transform = CATransform3DIdentity
        }
        doing.subtract([.hunting, .leaping])
        gaze = .zero
        updatePose(animated: true)
        updateLoops()
    }

    private func play(_ animations: [CAAnimation], on layer: CALayer, duration: CFTimeInterval, key: String, repeating: Bool = false) {
        guard isRunning, !Self.reduceMotion else { return }
        if repeating, let only = animations.first {
            layer.add(only, forKey: key)
            return
        }
        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = duration
        group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(group, forKey: key)
    }

    /// Added to wherever the part is.
    private static func keyframes(_ keyPath: String, _ values: [CGFloat], at times: [NSNumber]) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.keyTimes = times
        animation.isAdditive = true
        return animation
    }

    // MARK: Things that go on: the tail, breathing, listening, blinking

    private func updateLoops() {
        let running = isRunning
        let moving = running && !Self.reduceMotion
        swing(tail, key: "sway", on: moving && !doing.contains(.asleep), from: 5, to: -6, duration: 1.8)
        // What's tied to the tail sways with it.
        swing(tailFront, key: "sway", on: moving && !doing.contains(.asleep), from: 5, to: -6, duration: 1.8)
        swing(head, key: "tilt", on: moving && !doing.contains(.asleep) && Self.isListening, from: 11, to: -7, duration: 1.2)
        // Watching a drag: its back end wiggles, ready to pounce.
        // After the red dot, only as it crouches.
        let wiggles = doing.contains(.hunting) && (chase == nil || chase?.phase == .crouching)
        for part in [body, tail, tailFront] { shuffle(part, on: moving && wiggles) }
        shiver(body, on: moving && doing.contains(.stroked))
        if moving && doing.contains(.asleep) {
            if body.animation(forKey: "breathe") == nil {
                let breath = CABasicAnimation(keyPath: "transform.scale.y")
                breath.fromValue = 0
                breath.toValue = 0.035
                breath.isAdditive = true
                breath.duration = 1.6
                breath.autoreverses = true
                breath.repeatCount = .infinity
                breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                body.add(breath, forKey: "breathe")
            }
        } else {
            body.removeAnimation(forKey: "breathe")
        }
        loop("blink", on: running && !doing.contains(.asleep) && !Self.reduceMotion, every: 2.6...5.8) { [weak self] in self?.blink() }
        loop("z", on: running && doing.contains(.asleep), every: 1.3...1.3) { [weak self] in self?.pop(.z) }
        loop("note", on: running && Self.isListening && !doing.contains(.asleep), every: 1.6...1.6) { [weak self] in self?.pop(.note) }
        loop("late z", on: running && today.isLateNight && !doing.contains(.asleep), every: 4...8) { [weak self] in self?.pop(.z) }
        loop("heart", on: running && doing.contains(.stroked), every: 1.1...1.9) { [weak self] in self?.pop(.heart) }
        updateDayLoops(moving: moving)
    }

    /// The day's things that keep going: a bobbing balloon, a swaying lantern,
    /// a flickering candle, glows, a butterfly's wings, a fizzing sparkler.
    private func updateDayLoops(moving: Bool) {
        let day = today.day
        swing(balloon, key: "bob", on: moving && day == .valentine, from: 4, to: -3, duration: 2.4)
        swing(lantern, key: "sway", on: moving && day == .lunarNewYear, from: 5, to: -4, duration: 2.2)
        glow(lanternGlow, on: moving && day == .lunarNewYear, from: 0.12, to: 0.24, duration: 1.1)
        let lit = moving && day == .birthday && !used.contains(.cake)
        glow(cakeHalo, on: lit, from: 0.14, to: 0.28, duration: 0.7)
        flicker(flame, on: lit)
        glow(jackHalo, on: moving && day == .halloween, from: 0.14, to: 0.28, duration: 0.7)
        glow(jackFace, on: moving && day == .halloween, from: 0.75, to: 1, duration: 0.7)
        glow(sparklerHalo, on: moving && day == .newYearsEve, from: 0.14, to: 0.28, duration: 0.7)
        flap(wings, on: moving && day == .spring)
        let fizzing: Float = moving && day == .newYearsEve ? 1 : 0
        if fizz.birthRate != fizzing { instantly { fizz.birthRate = fizzing } }
    }

    /// Brighter and dimmer by turns, forever, while `on`; steady otherwise.
    private func glow(_ layer: CALayer, on: Bool, from: Float, to: Float, duration: CFTimeInterval) {
        guard on else { return layer.removeAnimation(forKey: "glow") }
        guard layer.animation(forKey: "glow") == nil else { return }
        let glow = CABasicAnimation(keyPath: "opacity")
        glow.fromValue = from
        glow.toValue = to
        glow.duration = duration
        glow.autoreverses = true
        glow.repeatCount = .infinity
        glow.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(glow, forKey: "glow")
    }

    /// A candle flame's flicker, forever, while `on`.
    private func flicker(_ layer: CALayer, on: Bool) {
        guard on else { return layer.removeAnimation(forKey: "flicker") }
        guard layer.animation(forKey: "flicker") == nil else { return }
        let times: [NSNumber] = [0, 0.2, 0.45, 0.7, 0.85, 1]
        let flicker = CAAnimationGroup()
        flicker.animations = [Self.keyframes("transform.scale.y", [0, 0.12, -0.06, 0.08, -0.03, 0], at: times),
                              Self.keyframes("transform.scale.x", [0, -0.08, 0.05, -0.05, 0.03, 0], at: times),
                              Self.keyframes("transform.rotation.z", [0, 3, -2, 2, -3, 0].map(CatPen.radians), at: times)]
        flicker.duration = 0.9
        flicker.repeatCount = .infinity
        layer.add(flicker, forKey: "flicker")
    }

    /// Wings opening and closing twice now and then, while `on`.
    private func flap(_ layer: CALayer, on: Bool) {
        guard on else { return layer.removeAnimation(forKey: "flap") }
        guard layer.animation(forKey: "flap") == nil else { return }
        let flap = Self.keyframes("transform.scale.x", [0, -0.65, 0, -0.65, 0, 0], at: [0, 0.07, 0.14, 0.21, 0.28, 1])
        flap.duration = 2.6
        flap.repeatCount = .infinity
        layer.add(flap, forKey: "flap")
    }

    /// Back and forth between two angles, forever, while `on`.
    private func swing(_ layer: CALayer, key: String, on: Bool, from: CGFloat, to: CGFloat, duration: CFTimeInterval) {
        guard on else { return layer.removeAnimation(forKey: key) }
        guard layer.animation(forKey: key) == nil else { return }
        let swing = CABasicAnimation(keyPath: "transform.rotation.z")
        swing.fromValue = CatPen.radians(from)
        swing.toValue = CatPen.radians(to)
        swing.isAdditive = true
        swing.duration = duration
        swing.autoreverses = true
        swing.repeatCount = .infinity
        swing.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(swing, forKey: key)
    }

    /// A quick little side-to-side, forever, while `on`.
    private func shuffle(_ layer: CALayer, on: Bool) {
        guard on else { return layer.removeAnimation(forKey: "wiggle") }
        guard layer.animation(forKey: "wiggle") == nil else { return }
        let wiggle = CABasicAnimation(keyPath: "transform.translation.x")
        wiggle.fromValue = -1.3
        wiggle.toValue = 1.3
        wiggle.isAdditive = true
        wiggle.duration = 0.15
        wiggle.autoreverses = true
        wiggle.repeatCount = .infinity
        layer.add(wiggle, forKey: "wiggle")
    }

    /// Purring, for as long as it's `on`.
    private func shiver(_ layer: CALayer, on: Bool) {
        guard on else { return layer.removeAnimation(forKey: "shiver") }
        guard layer.animation(forKey: "shiver") == nil else { return }
        let shiver = Self.keyframes("transform.translation.x", [0, 0.6, 0], at: [0, 0.5, 1])
        shiver.duration = 0.12
        shiver.repeatCount = .infinity
        layer.add(shiver, forKey: "shiver")
    }

    private func loop(_ key: String, on: Bool, every seconds: ClosedRange<Double>, _ action: @escaping @MainActor () -> Void) {
        guard on else {
            loops[key]?.cancel()
            loops[key] = nil
            return
        }
        guard loops[key] == nil else { return }
        loops[key] = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Double.random(in: seconds)))
                guard !Task.isCancelled else { return }
                action()
            }
        }
    }

    /// Runs `action` after a while; a newer call with the same key replaces it.
    private func after(_ seconds: Double, _ key: String, _ action: @escaping @MainActor () -> Void) {
        pending[key]?.cancel()
        pending[key] = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            action()
        }
    }

    /// Runs a move made of steps; a newer one with the same key replaces it,
    /// and closing the panel stops it.
    private func run(_ key: String, _ steps: @escaping @MainActor (NotesCat) async -> Void) {
        pending[key]?.cancel()
        pending[key] = Task { await steps(self) }
    }

    /// Waits between steps of a move; false if the move should stop.
    private func pause(_ seconds: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(seconds))
        return !Task.isCancelled && isRunning
    }

    // MARK: Little things that float up

    private enum Glyph {
        case bang, heart, spark, z, note, purr, mrrp, huh

        var text: String {
            switch self {
            case .bang: "!"
            case .heart: "♥"
            case .spark: "✦"
            case .z: "z"
            case .note: "♪"
            case .purr: "prrr"
            case .mrrp: "mrrp"
            case .huh: "?"
            }
        }

        var color: NSColor {
            switch self {
            case .bang: .controlAccentColor
            case .heart: NSColor(srgbRed: 0.937, green: 0.365, blue: 0.478, alpha: 1)
            case .spark: NSColor(srgbRed: 0.96, green: 0.71, blue: 0, alpha: 1)
            case .z, .note, .purr, .mrrp, .huh: .secondaryLabelColor
            }
        }

        var size: CGFloat { self == .purr || self == .mrrp ? 10 : self == .bang || self == .huh ? 15 : 12 }
    }

    /// Floats up beside its head and fades; with Reduce Motion it only fades.
    private func pop(_ glyph: Glyph, count: Int = 1) {
        guard isRunning, let host = layer else { return }
        let unit = bounds.height / CatPen.grid.height
        // Left of and above the head, over the header's empty space.
        let spots = [CGPoint(x: -6, y: 0.66), CGPoint(x: -18, y: 0.5), CGPoint(x: 6, y: 0.86)]
        var color = CGColor(gray: 0.5, alpha: 1)
        effectiveAppearance.performAsCurrentDrawingAppearance { color = glyph.color.cgColor }
        for index in 0..<count {
            let text = CATextLayer()
            let string = NSAttributedString(string: glyph.text, attributes: [
                .font: NSFont.systemFont(ofSize: glyph.size * unit * 76 / 42, weight: .bold),
                .foregroundColor: NSColor(cgColor: color) ?? .secondaryLabelColor,
            ])
            text.string = string
            text.alignmentMode = .center
            text.contentsScale = window?.backingScaleFactor ?? 2
            let size = string.size()
            text.bounds = CGRect(x: 0, y: 0, width: ceil(size.width) + 2, height: ceil(size.height))
            let spot = spots[index % spots.count]
            // Beside its head wherever it is, and whichever way it faces.
            let beside = spot.x * unit * 76 / 42
            text.position = CGPoint(x: (facing > 0 ? beside : bounds.width - beside) + (chase?.x ?? 0) * unit, y: bounds.height * spot.y)
            text.opacity = 0
            host.addSublayer(text)

            let duration: CFTimeInterval = glyph == .z ? 2.6 : 1.5
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 1, 0]
            fade.keyTimes = [0, 0.15, 1]
            var animations: [CAAnimation] = [fade]
            if !Self.reduceMotion {
                animations.append(Self.keyframes("transform.translation.y", [-3, 0, 14 * unit * 76 / 42], at: [0, 0.15, 1]))
                animations.append(Self.keyframes("transform.scale", [-0.3, 0, 0.05], at: [0, 0.15, 1]))
            }
            let group = CAAnimationGroup()
            group.animations = animations
            group.duration = duration
            group.beginTime = CACurrentMediaTime() + Double(index) * 0.18
            group.fillMode = .backwards
            text.add(group, forKey: "pop")
            Task {
                try? await Task.sleep(for: .seconds(duration + Double(index) * 0.18 + 0.1))
                text.removeFromSuperlayer()
            }
        }
    }

    private static let confetti: [UInt32] = [0xE2557F, 0xFFD15C, 0x5DCAA5, 0x7F77DD, 0x85B7EB]
    private static let sparks: [UInt32] = [0xFFD15C, 0xFFA53C, 0xEF9F27]

    /// Bits flung up from `start` (grid, y down) that tumble down and fade:
    /// confetti, sparks, crumbs, petals, red paper or coins. `falling` caps
    /// how fast they fall, like paper; coins spin and bounce on the header.
    /// None with Reduce Motion.
    private func fling(_ count: Int, from start: (x: CGFloat, y: CGFloat), spread: CGFloat, speed: CGFloat,
                       colors: [UInt32] = NotesCat.confetti, size: CGSize = CGSize(width: 3.4, height: 1.8),
                       life: Double = 1.6, gravity: CGFloat = 95, falling: CGFloat? = nil, coins: Bool = false) {
        guard isRunning, !Self.reduceMotion else { return }
        let scale = window?.backingScaleFactor ?? 2
        // Worked out 60 times a second, every other step kept.
        let dt: CGFloat = 1 / 60
        let steps = max(2, Int(life * 30)) * 2
        let span = CGFloat(life)
        for index in 0..<count {
            let bit = coins ? Self.coin(scale: scale) : Self.bit(size, color: colors[index % colors.count], scale: scale)
            let angle = -CGFloat.pi / 2 + CGFloat.random(in: -0.5...0.5) * spread
            let pace = speed * CGFloat.random(in: 0.6...1.2)
            var (x, y) = (start.x, start.y)
            var (vx, vy) = (cos(angle) * pace + (coins ? 6 : 0), sin(angle) * pace)
            let phase = CGFloat.random(in: 0...6)
            var points: [NSValue] = [], fades: [CGFloat] = [], spins: [CGFloat] = []
            var gone = false
            for step in 0...steps {
                if step.isMultiple(of: 2) {
                    let t = CGFloat(step) * dt
                    points.append(NSValue(point: CatPen.point(x, y)))
                    // Off the header's edge, it's gone.
                    gone = gone || (!coins && y > 78)
                    fades.append(gone ? 0 : max(0, min(1, (span - t) / min(0.4, span))))
                    spins.append(abs(cos(t * 9 + phase)) * 0.8 + 0.2)
                }
                vy += gravity * dt
                if let falling {
                    vx *= 0.96
                    vy = min(vy, falling)
                }
                x += vx * dt
                y += vy * dt
                if coins, y > 75.5 {
                    y = 75.5
                    vy = -vy * 0.3
                    vx *= 0.5
                }
            }
            let move = CAKeyframeAnimation(keyPath: "position")
            move.values = points
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = fades
            var animations: [CAAnimation] = [move, fade]
            if coins {
                let spin = CAKeyframeAnimation(keyPath: "transform.scale.x")
                spin.values = spins
                animations.append(spin)
            } else {
                let tumble = CABasicAnimation(keyPath: "transform.rotation.z")
                let turn = CGFloat.random(in: 0...(2 * .pi))
                tumble.fromValue = turn
                tumble.toValue = turn + CGFloat.random(in: -1...1) * 2 * .pi * span
                animations.append(tumble)
            }
            let group = CAAnimationGroup()
            group.animations = animations
            group.duration = life
            bit.opacity = 0
            fx.addSublayer(bit)
            bit.add(group, forKey: "fling")
            Task {
                try? await Task.sleep(for: .seconds(life + 0.1))
                bit.removeFromSuperlayer()
            }
        }
    }

    private static func bit(_ size: CGSize, color: UInt32, scale: CGFloat) -> CAShapeLayer {
        let bit = CAShapeLayer()
        let corner = min(0.5, size.width / 2.5, size.height / 2.5)
        bit.path = CGPath(roundedRect: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height),
                          cornerWidth: corner, cornerHeight: corner, transform: nil)
        bit.fillColor = CatPen.color(color)
        bit.contentsScale = scale
        return bit
    }

    /// A gold coin with a square hole.
    private static func coin(scale: CGFloat) -> CALayer {
        let coin = CALayer()
        let face = CAShapeLayer()
        face.path = CGPath(ellipseIn: CGRect(x: -1.9, y: -1.9, width: 3.8, height: 3.8), transform: nil)
        face.fillColor = CatPen.color(0xFFD15C)
        face.strokeColor = CatPen.color(0xC99A1E)
        face.lineWidth = 0.6
        let hole = CAShapeLayer()
        hole.path = CGPath(rect: CGRect(x: -0.6, y: -0.6, width: 1.2, height: 1.2), transform: nil)
        hole.fillColor = CatPen.color(0xC99A1E)
        for part in [face, hole] {
            part.contentsScale = scale
            coin.addSublayer(part)
        }
        return coin
    }

    /// Floats `text` off from each of `spots` (grid x and y, y down, and how
    /// far it goes each way in a second) and fades it; with Reduce Motion it
    /// only fades.
    private func drift(_ text: String, color: UInt32, size: CGFloat, from spots: [(CGFloat, CGFloat, CGFloat, CGFloat)], life: Double) {
        guard isRunning else { return }
        let string = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .bold),
            .foregroundColor: NSColor(cgColor: CatPen.color(color)) ?? .systemPink,
        ])
        let measured = string.size()
        for (x, y, dx, dy) in spots {
            let glyph = CATextLayer()
            glyph.string = string
            glyph.alignmentMode = .center
            glyph.contentsScale = window?.backingScaleFactor ?? 2
            glyph.bounds = CGRect(x: 0, y: 0, width: ceil(measured.width) + 2, height: ceil(measured.height))
            glyph.position = CatPen.point(x, y)
            glyph.opacity = 0
            fx.addSublayer(glyph)
            var animations: [CAAnimation] = [Self.keyframes("opacity", [1, 0], at: [0, 1])]
            if !Self.reduceMotion {
                animations.append(Self.keyframes("transform.translation.x", [0, dx * CGFloat(life)], at: [0, 1]))
                animations.append(Self.keyframes("transform.translation.y", [0, -dy * CGFloat(life)], at: [0, 1]))
            }
            let group = CAAnimationGroup()
            group.animations = animations
            group.duration = life
            glyph.add(group, forKey: "drift")
            Task {
                try? await Task.sleep(for: .seconds(life + 0.1))
                glyph.removeFromSuperlayer()
            }
        }
    }

    // MARK: Clicking the day's things

    /// The day's things that do something when clicked.
    private enum Prop: CaseIterable {
        case balloon, lantern, cake, jackOLantern, present, frog, fish, roses, envelope, sparkler

        var day: CatLook.Day {
            switch self {
            case .balloon: .valentine
            case .lantern, .envelope: .lunarNewYear
            case .cake: .birthday
            case .jackOLantern: .halloween
            case .present: .christmas
            case .frog: .leapDay
            case .fish: .catDay
            case .roses: .anniversary
            case .sparkler: .newYearsEve
            }
        }

        /// Where it's clicked, on the grid (y down).
        var area: CGRect {
            switch self {
            case .balloon: CGRect(x: 87, y: -13, width: 24, height: 33)
            case .lantern: CGRect(x: 94, y: 21, width: 20, height: 29)
            case .cake: CGRect(x: -2, y: 26, width: 24, height: 52)
            case .jackOLantern: CGRect(x: -2, y: 49, width: 26, height: 28)
            case .present: CGRect(x: -1, y: 50, width: 23, height: 27)
            case .frog: CGRect(x: -2, y: 60, width: 25, height: 17)
            case .fish: CGRect(x: 0, y: 62, width: 24, height: 15)
            case .roses: CGRect(x: 1, y: 50, width: 20, height: 27)
            case .envelope: CGRect(x: 0, y: 48, width: 21, height: 29)
            case .sparkler: CGRect(x: 2, y: 43, width: 16, height: 34)
            }
        }

        /// Tied to the tail, so gone while it sleeps.
        var onTail: Bool { self == .balloon || self == .lantern }
    }

    /// The day's thing at `point` (grid, y down), if it's there to click.
    private func prop(at point: CGPoint) -> Prop? {
        Prop.allCases.first { prop in
            prop.day == today.day && !used.contains(prop) && !(prop.onTail && doing.contains(.asleep)) && prop.area.contains(point)
        }
    }

    /// A point in the view, on the grid (y down).
    private func gridPoint(_ point: NSPoint) -> CGPoint {
        let scale = max(art.affineTransform().a, 0.01)
        return CGPoint(x: (point.x - art.position.x) / scale, y: CatPen.grid.height - (point.y - art.position.y) / scale)
    }

    private func click(_ prop: Prop) {
        guard isRunning else { return }
        stopIdleMove()
        wake(yawning: false)
        switch prop {
        case .balloon:
            // Pop: into hearts.
            used.insert(.balloon)
            instantly { balloon.opacity = 0 }
            drift("♥", color: 0xE2445C, size: 7, from: [(95, -2, -22, -14), (99, -4, -6, -22), (103, -2, 16, -16),
                                                         (97, 2, -14, -6), (102, 1, 22, -8), (99, -1, 4, -12)], life: 1.1)
            showHappy(for: 1.5)
        case .lantern:
            // Brighter for a moment, with gold sparks.
            instantly {
                lanternGlow.removeAnimation(forKey: "glow")
                lanternGlow.opacity = 0.55
            }
            fling(8, from: (104, 38), spread: 6.3, speed: 26, colors: [0xFFD15C, 0xFFB547], size: CGSize(width: 1.4, height: 1.4),
                  life: 0.7, gravity: 20)
            showHappy(for: 1.2)
            after(0.8, "lantern") { [weak self] in
                self?.instantly { self?.lanternGlow.opacity = 0.18 }
                self?.updateLoops()
            }
        case .cake:
            // The candle blown out, with a puff of smoke and confetti; lit again next time.
            used.insert(.cake)
            instantly {
                flame.isHidden = true
                cakeHalo.isHidden = true
            }
            updateLoops()
            play([Self.keyframes("opacity", [0, 0.8, 0], at: [0, 0.25, 1]), Self.keyframes("transform.translation.y", [0, 5], at: [0, 1])],
                 on: smoke, duration: 1.3, key: "smoke")
            fling(10, from: (10, 34), spread: 1.6, speed: 42)
            after(0.18, "cake") { [weak self] in self?.showHappy(for: 1.4) }
        case .jackOLantern:
            puffUp()
        case .present:
            // The lid flies off and yarn pops up.
            used.insert(.present)
            animate(0.4) {
                lid.opacity = 0
                if !Self.reduceMotion { lid.transform = CATransform3DRotate(CATransform3DMakeTranslation(-4, 16, 0), CatPen.radians(30), 0, 0, 1) }
            }
            after(Self.reduceMotion ? 0 : 0.15, "yarn") { [weak self] in
                self?.animate(0.4) { self?.yarn.transform = CATransform3DIdentity }
            }
            fling(12, from: (10.5, 55), spread: 1.8, speed: 44, colors: [0xFFD15C, 0x5DCAA5, 0xE2557F])
            hop()
            showHappy(for: 1.8)
        case .frog:
            // Off it leaps, and the cat pounces.
            used.insert(.frog)
            instantly { frog.opacity = 0 }
            let times: [NSNumber] = [0, 0.45, 1]
            play([Self.keyframes("transform.translation.x", [0, -12, -26], at: times),
                  Self.keyframes("transform.translation.y", [0, 20, -2], at: times),
                  Self.keyframes("opacity", [1, 1, 0], at: times)], on: frog, duration: 0.65, key: "leap")
            doing.insert(.startled)
            after(0.18, "pounce") { [weak self] in
                self?.hop()
                self?.pop(.bang)
            }
            after(0.9, "startled") { [weak self] in self?.doing.remove(.startled) }
        case .fish:
            // Eaten, with crumbs.
            used.insert(.fish)
            instantly { fish.opacity = 0 }
            fling(6, from: (11, 68), spread: 1.4, speed: 24, colors: [0x85B7EB, 0xB5D4F4])
            beHappy(for: 1.8, hearts: 3)
        case .roses:
            fling(9, from: (11, 56), spread: 2, speed: 34, colors: [0xD9363E, 0xE2445C, 0xF09595], size: CGSize(width: 2.4, height: 1.6), life: 1.5)
            showHappy(for: 1.5)
            pop(.heart, count: 2)
        case .envelope:
            // Open, and out come gold coins.
            used.insert(.envelope)
            instantly {
                flapShut.isHidden = true
                flapOpen.isHidden = false
            }
            fling(9, from: (10, 52), spread: 2.2, speed: 46, life: 1.7, gravity: 110, coins: true)
            showHappy(for: 1.7)
        case .sparkler:
            fling(22, from: (10, 49), spread: 6.3, speed: 62, colors: Self.sparks, size: CGSize(width: 1.8, height: 0.8), life: 0.7, gravity: 30)
            showHappy(for: 1.4)
        }
    }

    // MARK: The pointer and clicks

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let pointerArea { pointerHost?.removeTrackingArea(pointerArea) }
        pointerArea = nil
        // Its eyes follow the pointer anywhere over the panel.
        if let content = window?.contentView {
            let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
            content.addTrackingArea(area)
            pointerArea = area
            pointerHost = content
        }
        viewDidChangeBackingProperties()
        restart()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        guard isRunning, !doing.contains(.asleep) else { return }
        // On its way home it looks where it's going.
        if !doing.contains(.staring), chase == nil { look(at: NSEvent.mouseLocation) }
        pointerMoved(to: gridPoint(convert(event.locationInWindow, from: nil)))
    }

    override func mouseExited(with event: NSEvent) {
        endStroke()
    }

    override func mouseEntered(with event: NSEvent) {
        guard isRunning else { return }
        if doing.contains(.asleep) {
            wake()
        } else {
            twitch()
            stopDozing()
            restartDozing()
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    /// A balloon floats above its head, out of the view: a click there counts too.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if let view = super.hitTest(point) { return view }
        guard isRunning, let superview else { return nil }
        return prop(at: gridPoint(convert(point, from: superview))) == .balloon ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        if let prop = prop(at: gridPoint(convert(event.locationInWindow, from: nil))) {
            click(prop)
        } else {
            pet()
        }
    }

    override func isAccessibilityElement() -> Bool { !isPortrait }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? {
        (name.isEmpty ? "Cat" : "\(name) the cat") + (doing.contains(.asleep) ? ", asleep" : "")
    }
    override func accessibilityHelp() -> String? { "Pet the cat" }
    override func accessibilityPerformPress() -> Bool {
        pet()
        return true
    }
}

/// Draws the cat's shapes from the mock-up's grid (120 × 76, y down) in Core
/// Animation's coordinates (y up), around an origin for parts drawn about
/// their own middle (the head at 41, 36), turned `turn` degrees clockwise
/// about it.
struct CatPen {
    static let grid = CGSize(width: 120, height: 76)

    let path = CGMutablePath()
    private let origin: (x: CGFloat, y: CGFloat)
    private let turn: CGFloat

    init(_ origin: (x: CGFloat, y: CGFloat) = (0, 0), turn: CGFloat = 0, _ draw: (CatPen) -> Void) {
        self.origin = origin
        self.turn = turn
        draw(self)
    }

    static func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: x, y: grid.height - y)
    }

    private func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        let angle = Self.radians(turn)
        return Self.point(origin.x + x * cos(angle) - y * sin(angle), origin.y + x * sin(angle) + y * cos(angle))
    }

    func m(_ x: CGFloat, _ y: CGFloat) { path.move(to: at(x, y)) }
    func l(_ x: CGFloat, _ y: CGFloat) { path.addLine(to: at(x, y)) }
    func q(_ cx: CGFloat, _ cy: CGFloat, _ x: CGFloat, _ y: CGFloat) { path.addQuadCurve(to: at(x, y), control: at(cx, cy)) }
    func c(_ c1x: CGFloat, _ c1y: CGFloat, _ c2x: CGFloat, _ c2y: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        path.addCurve(to: at(x, y), control1: at(c1x, c1y), control2: at(c2x, c2y))
    }
    func z() { path.closeSubpath() }

    /// An ellipse, itself turned `turn` degrees clockwise.
    func ellipse(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat, turn: CGFloat = 0) {
        let center = at(cx, cy)
        let transform = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: -Self.radians(self.turn + turn))
        path.addEllipse(in: CGRect(x: -rx, y: -ry, width: 2 * rx, height: 2 * ry), transform: transform)
    }

    /// A rectangle with rounded corners, from its top left corner.
    func roundedRect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, radius: CGFloat) {
        let center = at(x + width / 2, y + height / 2)
        let transform = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: -Self.radians(turn))
        path.addRoundedRect(in: CGRect(x: -width / 2, y: -height / 2, width: width, height: height),
                            cornerWidth: radius, cornerHeight: radius, transform: transform)
    }

    /// A layer the size of the grid, for a group of shapes.
    static func layer() -> CALayer {
        let layer = CALayer()
        layer.frame = CGRect(origin: .zero, size: grid)
        return layer
    }

    /// A layer the size of the grid that turns and moves about `pivot`, so
    /// shapes drawn on it stay at their grid points.
    static func part(pivot: CGPoint) -> CALayer {
        let layer = CALayer()
        layer.bounds = CGRect(origin: .zero, size: grid)
        layer.anchorPoint = CGPoint(x: pivot.x / grid.width, y: pivot.y / grid.height)
        layer.position = pivot
        return layer
    }

    static func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    static func radians(_ degrees: CGFloat) -> CGFloat { degrees * .pi / 180 }
}
