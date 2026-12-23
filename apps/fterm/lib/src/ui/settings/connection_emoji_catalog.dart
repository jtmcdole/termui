/// Category grouping for curated relay connection tab emojis.
enum ConnectionEmojiCategory {
  /// Computers, servers, cloud, containers, and developer tools.
  dev('Dev'),

  /// Locks, security, alerts, fire, and colored status dots.
  status('Status'),

  /// Expressive single-glyph animals (penguin, whale, fox, octopus, etc.).
  animals('Animals'),

  /// Fruits and common food/drink icons.
  fruit('Fruit'),

  /// Buildings, globes, landmarks, and environments.
  places('Places'),

  /// General tools, tags, rockets, and everyday symbols.
  objects('Objects');

  /// Short tab label shown in the inline emoji picker.
  final String label;

  const ConnectionEmojiCategory(this.label);
}

/// Single searchable emoji entry in [ConnectionEmojiCatalog].
typedef ConnectionEmojiEntry = ({
  String emoji,
  String name,
  ConnectionEmojiCategory category,
  String keywords,
});

typedef _EmojiRow = (String emoji, String name, String keywords);

/// Zero-dependency curated catalog of universally rendered, single-grapheme
/// emojis tailored for `fterm` remote relay tabs.
///
/// Every entry is chosen for legibility at 11-14px across Windows Segoe UI
/// Emoji, Apple Color Emoji, and bundled `NotoColorEmoji-COLRv1.ttf`.
final class ConnectionEmojiCatalog {
  const ConnectionEmojiCatalog._();

  static const Map<ConnectionEmojiCategory, List<_EmojiRow>>
  _catalogByCategory = <ConnectionEmojiCategory, List<_EmojiRow>>{
    .dev: <_EmojiRow>[
      ('🚀', 'Rocket', 'rocket launch deploy prod production fast ship'),
      ('☁️', 'Cloud', 'cloud relay gcp aws azure remote server'),
      (
        '🖥️',
        'Desktop Computer',
        'desktop computer monitor workstation server host terminal',
      ),
      ('💻', 'Laptop', 'laptop notebook computer dev local macbook'),
      ('⌨️', 'Keyboard', 'keyboard input cli shell terminal typing'),
      ('🖱️', 'Computer Mouse', 'mouse pointer computer hardware'),
      ('🐳', 'Whale', 'whale docker container kubernetes k8s ocean dev'),
      ('📦', 'Package', 'package box container bundle build artifact release'),
      (
        '🛠️',
        'Hammer and Wrench',
        'tools build wrench hammer devops maintenance fix',
      ),
      ('⚙️', 'Gear', 'gear settings config engine daemon service'),
      ('🔧', 'Wrench', 'wrench tool fix debug patch'),
      ('🧰', 'Toolbox', 'toolbox utilities kit toolkit devops'),
      ('🧪', 'Test Tube', 'test tube staging qa lab experiment sandbox'),
      ('🧬', 'DNA', 'dna core science compute genome'),
      ('🤖', 'Robot', 'robot bot agent ai automation ci worker'),
      ('🛰️', 'Satellite', 'satellite remote uplink orbital relay edge'),
      (
        '📡',
        'Satellite Antenna',
        'antenna radar signal broadcast stream relay network',
      ),
      ('🔌', 'Electric Plug', 'plug socket connect port power api'),
      ('🔋', 'Battery', 'battery power energy charge'),
      ('💾', 'Floppy Disk', 'floppy disk save storage database db backup'),
      ('💿', 'Optical Disk', 'disk cd iso image storage media'),
      ('🗄️', 'File Cabinet', 'cabinet archive database db storage files'),
      ('🪟', 'Window', 'window windows win32 pc desktop'),
      ('🐞', 'Lady Beetle', 'bug debug issue beetle qa'),
      ('⚡', 'High Voltage', 'lightning bolt zap fast performance gpu turbo'),
    ],
    .status: <_EmojiRow>[
      ('🔒', 'Locked', 'lock locked secure security tls ssl ssh private auth'),
      ('🔓', 'Unlocked', 'unlock unlocked open dev local loopback'),
      (
        '🔐',
        'Locked with Key',
        'lock key vault secret credentials iap auth tls',
      ),
      ('🔑', 'Key', 'key ssh token auth secret access'),
      ('🛡️', 'Shield', 'shield firewall vpn security guard protect'),
      ('🔥', 'Fire', 'fire flame hot prod production incident alert live'),
      ('⚠️', 'Warning', 'warning caution alert prod danger'),
      (
        '🚨',
        'Police Car Light',
        'siren alert emergency oncall incident critical',
      ),
      ('✅', 'Check Mark Button', 'check ok pass healthy green verified'),
      ('❌', 'Cross Mark', 'cross error stop fail red'),
      ('🟢', 'Green Circle', 'green dot circle status dev healthy ok'),
      ('🟡', 'Yellow Circle', 'yellow dot circle status staging warn canary'),
      ('🟠', 'Orange Circle', 'orange dot circle status preprod beta'),
      ('🔴', 'Red Circle', 'red dot circle status prod production critical'),
      ('🔵', 'Blue Circle', 'blue dot circle status info cloud'),
      ('🟣', 'Purple Circle', 'purple dot circle status lab sandbox'),
      ('⚪', 'White Circle', 'white dot circle status neutral local'),
      ('⚫', 'Black Circle', 'black dot circle status dark'),
      ('⭐', 'Star', 'star favorite primary main default'),
      ('💎', 'Gem Stone', 'gem diamond ruby crystal premium'),
      ('🎯', 'Bullseye', 'target bullseye goal focus dart'),
      ('💥', 'Collision', 'boom explosion crash stress bench'),
    ],
    .animals: <_EmojiRow>[
      ('🐧', 'Penguin', 'penguin linux tux ubuntu debian arch'),
      ('🦊', 'Fox', 'fox animal firefox gitlab rust'),
      ('🐙', 'Octopus', 'octopus octocat github ocean tentacle'),
      ('🦉', 'Owl', 'owl bird night watch monitor'),
      ('🐻', 'Bear', 'bear animal grizzly forest'),
      ('🐱', 'Cat Face', 'cat kitty feline pet'),
      ('🐶', 'Dog Face', 'dog puppy pet hound'),
      ('🦁', 'Lion', 'lion king animal brave'),
      ('🐯', 'Tiger Face', 'tiger cat fierce animal'),
      ('🐺', 'Wolf', 'wolf pack animal alpha'),
      ('🐸', 'Frog', 'frog toad green amphibian'),
      ('🦀', 'Crab', 'crab ferris rust ocean'),
      ('🐬', 'Dolphin', 'dolphin sea ocean fast mysql'),
      ('🦈', 'Shark', 'shark wireshark ocean packet'),
      ('🐝', 'Honeybee', 'bee honeybee worker swarm hive'),
      ('🦋', 'Butterfly', 'butterfly flutter wing insect'),
      ('🐉', 'Dragon', 'dragon llvm fire mythical'),
      ('🦄', 'Unicorn', 'unicorn magic rare horse'),
      ('🐢', 'Turtle', 'turtle tortoise slow steady shell'),
      ('🦅', 'Eagle', 'eagle bird hawk falcon'),
      ('🐘', 'Elephant', 'elephant postgres postgresql php db'),
      ('🐹', 'Hamster', 'hamster gopher go golang rodent'),
      ('🐍', 'Snake', 'snake python script reptile'),
      ('🦜', 'Parrot', 'parrot bird tropical echo'),
    ],
    .fruit: <_EmojiRow>[
      ('🍎', 'Red Apple', 'apple mac macos fruit red'),
      ('🍏', 'Green Apple', 'apple green fruit fresh'),
      ('🍐', 'Pear', 'pear fruit green'),
      ('🍊', 'Tangerine', 'orange tangerine citrus fruit'),
      ('🍋', 'Lemon', 'lemon yellow citrus fruit'),
      ('🍌', 'Banana', 'banana yellow fruit tropical'),
      ('🍉', 'Watermelon', 'watermelon melon fruit summer'),
      ('🍇', 'Grapes', 'grapes purple fruit wine'),
      ('🍓', 'Strawberry', 'strawberry berry red fruit'),
      ('🫐', 'Blueberries', 'blueberry blueberries berry fruit'),
      ('🍒', 'Cherries', 'cherry cherries red fruit pick'),
      ('🍑', 'Peach', 'peach fruit soft'),
      ('🥭', 'Mango', 'mango fruit tropical'),
      ('🍍', 'Pineapple', 'pineapple fruit tropical'),
      ('🥝', 'Kiwi Fruit', 'kiwi fruit green'),
      ('🥑', 'Avocado', 'avocado green fruit guac'),
      ('🌶️', 'Hot Pepper', 'pepper chili spicy hot'),
      ('🍕', 'Pizza', 'pizza food slice'),
      ('🌮', 'Taco', 'taco food'),
      ('☕', 'Hot Beverage', 'coffee java espresso tea cafe mug'),
    ],
    .places: <_EmojiRow>[
      ('🏠', 'House', 'home house local localhost homelab lan'),
      ('🏢', 'Office Building', 'office work corp enterprise company building'),
      ('🏭', 'Factory', 'factory build ci pipeline farm cluster'),
      ('🏰', 'Castle', 'castle bastion fortress gateway jump'),
      ('🗼', 'Tokyo Tower', 'tower tokyo asia japan region'),
      ('🗽', 'Statue of Liberty', 'liberty nyc us east america region'),
      ('🌉', 'Bridge at Night', 'bridge sf west sanfrancisco tunnel relay'),
      ('🏔️', 'Snow-Capped Mountain', 'mountain peak alpine summit region'),
      ('🌋', 'Volcano', 'volcano lava mountain hot'),
      ('🏝️', 'Desert Island', 'island sandbox isolated remote airgap'),
      ('🏕️', 'Camping', 'camp tent outdoor basecamp'),
      ('🌍', 'Globe Europe-Africa', 'globe earth world europe emea region'),
      ('🌎', 'Globe Americas', 'globe earth world americas us region'),
      ('🌏', 'Globe Asia-Australia', 'globe earth world asia apac region'),
      ('🌐', 'Globe with Meridians', 'globe web internet network global dns'),
      ('🧭', 'Compass', 'compass navigate route proxy direction'),
      ('✈️', 'Airplane', 'airplane flight travel remote cloud'),
      ('🚂', 'Locomotive', 'train railway rails express'),
      ('⛵', 'Sailboat', 'boat sail ship sea helm'),
      ('⚓', 'Anchor', 'anchor port harbor dock stable'),
    ],
    .objects: <_EmojiRow>[
      ('🔍', 'Magnifying Glass', 'search inspect trace debug audit'),
      ('📊', 'Bar Chart', 'chart metrics stats telemetry grafana analytics'),
      ('📈', 'Chart Increasing', 'graph monitor growth metrics perf'),
      ('📋', 'Clipboard', 'clipboard logs notes tasks board'),
      ('📁', 'File Folder', 'folder directory files repo workspace'),
      ('📜', 'Scroll', 'scroll log script history transcript'),
      ('🏷️', 'Label', 'tag label release version badge'),
      ('📌', 'Pushpin', 'pin pinned sticky bookmark'),
      ('🔔', 'Bell', 'bell alert notify chime alarm'),
      ('🎵', 'Musical Note', 'music audio sound media'),
      ('🎨', 'Artist Palette', 'palette shader art theme design ui'),
      ('🎮', 'Video Game', 'game controller play gpu fun'),
      ('🧠', 'Brain', 'brain ml llm ai compute think'),
      ('🔬', 'Microscope', 'microscope profile benchmark inspect lab'),
      ('🔭', 'Telescope', 'telescope observe observability trace remote'),
      ('🧲', 'Magnet', 'magnet attract sync pull'),
      ('🔮', 'Crystal Ball', 'crystal magic preview future'),
      ('🏴‍☠️', 'Pirate Flag', 'pirate flag hackctf pentest security'),
      ('🏁', 'Chequered Flag', 'flag finish race benchmark goal'),
      ('🌈', 'Rainbow', 'rainbow color spectrum pride theme'),
      ('☀️', 'Sun', 'sun light bright day warm'),
      ('🌙', 'Crescent Moon', 'moon night dark sleep'),
      ('❄️', 'Snowflake', 'snow freeze cold nix nixos immutable'),
      ('🍀', 'Four Leaf Clover', 'clover luck green leaf'),
    ],
  };

  /// Ordered curated emoji catalog (135 entries across 6 categories).
  static final List<ConnectionEmojiEntry> entries =
      List<ConnectionEmojiEntry>.unmodifiable(<ConnectionEmojiEntry>[
        for (final MapEntry(key: category, value: rows)
            in _catalogByCategory.entries)
          for (final (emoji, name, keywords) in rows)
            (emoji: emoji, name: name, category: category, keywords: keywords),
      ]);

  /// Filters [entries] by optional [category] and space-separated [query]
  /// terms matching name, keywords, or emoji glyph.
  static List<ConnectionEmojiEntry> search({
    String query = '',
    ConnectionEmojiCategory? category,
  }) {
    final normalized = query.trim().toLowerCase();
    final terms = normalized.isEmpty
        ? const <String>[]
        : normalized.split(RegExp(r'\s+'));
    return <ConnectionEmojiEntry>[
      for (final entry in entries)
        if (_matches(entry, category: category, terms: terms)) entry,
    ];
  }

  /// Returns a compact, platform-specific hint pointing users to their OS
  /// emoji picker for any glyph outside the curated catalog.
  static String osEmojiShortcutHint({
    required bool isMacOs,
    required bool isWindows,
  }) {
    if (isMacOs) return 'More emojis: Ctrl + ⌘ + Space';
    if (isWindows) return 'More emojis: Win + .';
    return 'More emojis: Ctrl + . or paste';
  }

  static bool _matches(
    ConnectionEmojiEntry entry, {
    required ConnectionEmojiCategory? category,
    required List<String> terms,
  }) {
    if (category != null && entry.category != category) return false;
    if (terms.isEmpty) return true;
    final haystack =
        '${entry.name.toLowerCase()} ${entry.keywords} ${entry.category.label.toLowerCase()}';
    for (final term in terms) {
      if (!haystack.contains(term) && !entry.emoji.contains(term)) {
        return false;
      }
    }
    return true;
  }
}
