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

/// Zero-dependency curated catalog of universally rendered, single-grapheme
/// emojis tailored for `fterm` remote relay tabs.
///
/// Every entry is chosen for legibility at 11-14px across Windows Segoe UI
/// Emoji, Apple Color Emoji, and bundled `NotoColorEmoji-COLRv1.ttf`.
final class ConnectionEmojiCatalog {
  const ConnectionEmojiCatalog._();

  /// Ordered curated emoji catalog (~136 entries across 6 categories).
  static const List<ConnectionEmojiEntry> entries = <ConnectionEmojiEntry>[
    // --- Dev & Tech ---
    (
      emoji: '🚀',
      name: 'Rocket',
      category: .dev,
      keywords: 'rocket launch deploy prod production fast ship',
    ),
    (
      emoji: '☁️',
      name: 'Cloud',
      category: .dev,
      keywords: 'cloud relay gcp aws azure remote server',
    ),
    (
      emoji: '🖥️',
      name: 'Desktop Computer',
      category: .dev,
      keywords: 'desktop computer monitor workstation server host terminal',
    ),
    (
      emoji: '💻',
      name: 'Laptop',
      category: .dev,
      keywords: 'laptop notebook computer dev local macbook',
    ),
    (
      emoji: '⌨️',
      name: 'Keyboard',
      category: .dev,
      keywords: 'keyboard input cli shell terminal typing',
    ),
    (
      emoji: '🖱️',
      name: 'Computer Mouse',
      category: .dev,
      keywords: 'mouse pointer computer hardware',
    ),
    (
      emoji: '🐳',
      name: 'Whale',
      category: .dev,
      keywords: 'whale docker container kubernetes k8s ocean dev',
    ),
    (
      emoji: '📦',
      name: 'Package',
      category: .dev,
      keywords: 'package box container bundle build artifact release',
    ),
    (
      emoji: '🛠️',
      name: 'Hammer and Wrench',
      category: .dev,
      keywords: 'tools build wrench hammer devops maintenance fix',
    ),
    (
      emoji: '⚙️',
      name: 'Gear',
      category: .dev,
      keywords: 'gear settings config engine daemon service',
    ),
    (
      emoji: '🔧',
      name: 'Wrench',
      category: .dev,
      keywords: 'wrench tool fix debug patch',
    ),
    (
      emoji: '🧰',
      name: 'Toolbox',
      category: .dev,
      keywords: 'toolbox utilities kit toolkit devops',
    ),
    (
      emoji: '🧪',
      name: 'Test Tube',
      category: .dev,
      keywords: 'test tube staging qa lab experiment sandbox',
    ),
    (
      emoji: '🧬',
      name: 'DNA',
      category: .dev,
      keywords: 'dna core science compute genome',
    ),
    (
      emoji: '🤖',
      name: 'Robot',
      category: .dev,
      keywords: 'robot bot agent ai automation ci worker',
    ),
    (
      emoji: '🛰️',
      name: 'Satellite',
      category: .dev,
      keywords: 'satellite remote uplink orbital relay edge',
    ),
    (
      emoji: '📡',
      name: 'Satellite Antenna',
      category: .dev,
      keywords: 'antenna radar signal broadcast stream relay network',
    ),
    (
      emoji: '🔌',
      name: 'Electric Plug',
      category: .dev,
      keywords: 'plug socket connect port power api',
    ),
    (
      emoji: '🔋',
      name: 'Battery',
      category: .dev,
      keywords: 'battery power energy charge',
    ),
    (
      emoji: '💾',
      name: 'Floppy Disk',
      category: .dev,
      keywords: 'floppy disk save storage database db backup',
    ),
    (
      emoji: '💿',
      name: 'Optical Disk',
      category: .dev,
      keywords: 'disk cd iso image storage media',
    ),
    (
      emoji: '🗄️',
      name: 'File Cabinet',
      category: .dev,
      keywords: 'cabinet archive database db storage files',
    ),
    (
      emoji: '🪟',
      name: 'Window',
      category: .dev,
      keywords: 'window windows win32 pc desktop',
    ),
    (
      emoji: '🐞',
      name: 'Lady Beetle',
      category: .dev,
      keywords: 'bug debug issue beetle qa',
    ),
    (
      emoji: '⚡',
      name: 'High Voltage',
      category: .dev,
      keywords: 'lightning bolt zap fast performance gpu turbo',
    ),
    // --- Security & Status ---
    (
      emoji: '🔒',
      name: 'Locked',
      category: .status,
      keywords: 'lock locked secure security tls ssl ssh private auth',
    ),
    (
      emoji: '🔓',
      name: 'Unlocked',
      category: .status,
      keywords: 'unlock unlocked open dev local loopback',
    ),
    (
      emoji: '🔐',
      name: 'Locked with Key',
      category: .status,
      keywords: 'lock key vault secret credentials iap auth tls',
    ),
    (
      emoji: '🔑',
      name: 'Key',
      category: .status,
      keywords: 'key ssh token auth secret access',
    ),
    (
      emoji: '🛡️',
      name: 'Shield',
      category: .status,
      keywords: 'shield firewall vpn security guard protect',
    ),
    (
      emoji: '🔥',
      name: 'Fire',
      category: .status,
      keywords: 'fire flame hot prod production incident alert live',
    ),
    (
      emoji: '⚠️',
      name: 'Warning',
      category: .status,
      keywords: 'warning caution alert prod danger',
    ),
    (
      emoji: '🚨',
      name: 'Police Car Light',
      category: .status,
      keywords: 'siren alert emergency oncall incident critical',
    ),
    (
      emoji: '✅',
      name: 'Check Mark Button',
      category: .status,
      keywords: 'check ok pass healthy green verified',
    ),
    (
      emoji: '❌',
      name: 'Cross Mark',
      category: .status,
      keywords: 'cross error stop fail red',
    ),
    (
      emoji: '🟢',
      name: 'Green Circle',
      category: .status,
      keywords: 'green dot circle status dev healthy ok',
    ),
    (
      emoji: '🟡',
      name: 'Yellow Circle',
      category: .status,
      keywords: 'yellow dot circle status staging warn canary',
    ),
    (
      emoji: '🟠',
      name: 'Orange Circle',
      category: .status,
      keywords: 'orange dot circle status preprod beta',
    ),
    (
      emoji: '🔴',
      name: 'Red Circle',
      category: .status,
      keywords: 'red dot circle status prod production critical',
    ),
    (
      emoji: '🔵',
      name: 'Blue Circle',
      category: .status,
      keywords: 'blue dot circle status info cloud',
    ),
    (
      emoji: '🟣',
      name: 'Purple Circle',
      category: .status,
      keywords: 'purple dot circle status lab sandbox',
    ),
    (
      emoji: '⚪',
      name: 'White Circle',
      category: .status,
      keywords: 'white dot circle status neutral local',
    ),
    (
      emoji: '⚫',
      name: 'Black Circle',
      category: .status,
      keywords: 'black dot circle status dark',
    ),
    (
      emoji: '⭐',
      name: 'Star',
      category: .status,
      keywords: 'star favorite primary main default',
    ),
    (
      emoji: '💎',
      name: 'Gem Stone',
      category: .status,
      keywords: 'gem diamond ruby crystal premium',
    ),
    (
      emoji: '🎯',
      name: 'Bullseye',
      category: .status,
      keywords: 'target bullseye goal focus dart',
    ),
    (
      emoji: '💥',
      name: 'Collision',
      category: .status,
      keywords: 'boom explosion crash stress bench',
    ),
    // --- Animals ---
    (
      emoji: '🐧',
      name: 'Penguin',
      category: .animals,
      keywords: 'penguin linux tux ubuntu debian arch',
    ),
    (
      emoji: '🦊',
      name: 'Fox',
      category: .animals,
      keywords: 'fox animal firefox gitlab rust',
    ),
    (
      emoji: '🐙',
      name: 'Octopus',
      category: .animals,
      keywords: 'octopus octocat github ocean tentacle',
    ),
    (
      emoji: '🦉',
      name: 'Owl',
      category: .animals,
      keywords: 'owl bird night watch monitor',
    ),
    (
      emoji: '🐻',
      name: 'Bear',
      category: .animals,
      keywords: 'bear animal grizzly forest',
    ),
    (
      emoji: '🐱',
      name: 'Cat Face',
      category: .animals,
      keywords: 'cat kitty feline pet',
    ),
    (
      emoji: '🐶',
      name: 'Dog Face',
      category: .animals,
      keywords: 'dog puppy pet hound',
    ),
    (
      emoji: '🦁',
      name: 'Lion',
      category: .animals,
      keywords: 'lion king animal brave',
    ),
    (
      emoji: '🐯',
      name: 'Tiger Face',
      category: .animals,
      keywords: 'tiger cat fierce animal',
    ),
    (
      emoji: '🐺',
      name: 'Wolf',
      category: .animals,
      keywords: 'wolf pack animal alpha',
    ),
    (
      emoji: '🐸',
      name: 'Frog',
      category: .animals,
      keywords: 'frog toad green amphibian',
    ),
    (
      emoji: '🦀',
      name: 'Crab',
      category: .animals,
      keywords: 'crab ferris rust ocean',
    ),
    (
      emoji: '🐬',
      name: 'Dolphin',
      category: .animals,
      keywords: 'dolphin sea ocean fast mysql',
    ),
    (
      emoji: '🦈',
      name: 'Shark',
      category: .animals,
      keywords: 'shark wireshark ocean packet',
    ),
    (
      emoji: '🐝',
      name: 'Honeybee',
      category: .animals,
      keywords: 'bee honeybee worker swarm hive',
    ),
    (
      emoji: '🦋',
      name: 'Butterfly',
      category: .animals,
      keywords: 'butterfly flutter wing insect',
    ),
    (
      emoji: '🐉',
      name: 'Dragon',
      category: .animals,
      keywords: 'dragon llvm fire mythical',
    ),
    (
      emoji: '🦄',
      name: 'Unicorn',
      category: .animals,
      keywords: 'unicorn magic rare horse',
    ),
    (
      emoji: '🐢',
      name: 'Turtle',
      category: .animals,
      keywords: 'turtle tortoise slow steady shell',
    ),
    (
      emoji: '🦅',
      name: 'Eagle',
      category: .animals,
      keywords: 'eagle bird hawk falcon',
    ),
    (
      emoji: '🐘',
      name: 'Elephant',
      category: .animals,
      keywords: 'elephant postgres postgresql php db',
    ),
    (
      emoji: '🐹',
      name: 'Hamster',
      category: .animals,
      keywords: 'hamster gopher go golang rodent',
    ),
    (
      emoji: '🐍',
      name: 'Snake',
      category: .animals,
      keywords: 'snake python script reptile',
    ),
    (
      emoji: '🦜',
      name: 'Parrot',
      category: .animals,
      keywords: 'parrot bird tropical echo',
    ),
    // --- Fruit & Food ---
    (
      emoji: '🍎',
      name: 'Red Apple',
      category: .fruit,
      keywords: 'apple mac macos fruit red',
    ),
    (
      emoji: '🍏',
      name: 'Green Apple',
      category: .fruit,
      keywords: 'apple green fruit fresh',
    ),
    (emoji: '🍐', name: 'Pear', category: .fruit, keywords: 'pear fruit green'),
    (
      emoji: '🍊',
      name: 'Tangerine',
      category: .fruit,
      keywords: 'orange tangerine citrus fruit',
    ),
    (
      emoji: '🍋',
      name: 'Lemon',
      category: .fruit,
      keywords: 'lemon yellow citrus fruit',
    ),
    (
      emoji: '🍌',
      name: 'Banana',
      category: .fruit,
      keywords: 'banana yellow fruit tropical',
    ),
    (
      emoji: '🍉',
      name: 'Watermelon',
      category: .fruit,
      keywords: 'watermelon melon fruit summer',
    ),
    (
      emoji: '🍇',
      name: 'Grapes',
      category: .fruit,
      keywords: 'grapes purple fruit wine',
    ),
    (
      emoji: '🍓',
      name: 'Strawberry',
      category: .fruit,
      keywords: 'strawberry berry red fruit',
    ),
    (
      emoji: '🫐',
      name: 'Blueberries',
      category: .fruit,
      keywords: 'blueberry blueberries berry fruit',
    ),
    (
      emoji: '🍒',
      name: 'Cherries',
      category: .fruit,
      keywords: 'cherry cherries red fruit pick',
    ),
    (
      emoji: '🍑',
      name: 'Peach',
      category: .fruit,
      keywords: 'peach fruit soft',
    ),
    (
      emoji: '🥭',
      name: 'Mango',
      category: .fruit,
      keywords: 'mango fruit tropical',
    ),
    (
      emoji: '🍍',
      name: 'Pineapple',
      category: .fruit,
      keywords: 'pineapple fruit tropical',
    ),
    (
      emoji: '🥝',
      name: 'Kiwi Fruit',
      category: .fruit,
      keywords: 'kiwi fruit green',
    ),
    (
      emoji: '🥑',
      name: 'Avocado',
      category: .fruit,
      keywords: 'avocado green fruit guac',
    ),
    (
      emoji: '🌶️',
      name: 'Hot Pepper',
      category: .fruit,
      keywords: 'pepper chili spicy hot',
    ),
    (
      emoji: '🍕',
      name: 'Pizza',
      category: .fruit,
      keywords: 'pizza food slice',
    ),
    (emoji: '🌮', name: 'Taco', category: .fruit, keywords: 'taco food'),
    (
      emoji: '☕',
      name: 'Hot Beverage',
      category: .fruit,
      keywords: 'coffee java espresso tea cafe mug',
    ),
    // --- Places & Travel ---
    (
      emoji: '🏠',
      name: 'House',
      category: .places,
      keywords: 'home house local localhost homelab lan',
    ),
    (
      emoji: '🏢',
      name: 'Office Building',
      category: .places,
      keywords: 'office work corp enterprise company building',
    ),
    (
      emoji: '🏭',
      name: 'Factory',
      category: .places,
      keywords: 'factory build ci pipeline farm cluster',
    ),
    (
      emoji: '🏰',
      name: 'Castle',
      category: .places,
      keywords: 'castle bastion fortress gateway jump',
    ),
    (
      emoji: '🗼',
      name: 'Tokyo Tower',
      category: .places,
      keywords: 'tower tokyo asia japan region',
    ),
    (
      emoji: '🗽',
      name: 'Statue of Liberty',
      category: .places,
      keywords: 'liberty nyc us east america region',
    ),
    (
      emoji: '🌉',
      name: 'Bridge at Night',
      category: .places,
      keywords: 'bridge sf west sanfrancisco tunnel relay',
    ),
    (
      emoji: '🏔️',
      name: 'Snow-Capped Mountain',
      category: .places,
      keywords: 'mountain peak alpine summit region',
    ),
    (
      emoji: '🌋',
      name: 'Volcano',
      category: .places,
      keywords: 'volcano lava mountain hot',
    ),
    (
      emoji: '🏝️',
      name: 'Desert Island',
      category: .places,
      keywords: 'island sandbox isolated remote airgap',
    ),
    (
      emoji: '🏕️',
      name: 'Camping',
      category: .places,
      keywords: 'camp tent outdoor basecamp',
    ),
    (
      emoji: '🌍',
      name: 'Globe Europe-Africa',
      category: .places,
      keywords: 'globe earth world europe emea region',
    ),
    (
      emoji: '🌎',
      name: 'Globe Americas',
      category: .places,
      keywords: 'globe earth world americas us region',
    ),
    (
      emoji: '🌏',
      name: 'Globe Asia-Australia',
      category: .places,
      keywords: 'globe earth world asia apac region',
    ),
    (
      emoji: '🌐',
      name: 'Globe with Meridians',
      category: .places,
      keywords: 'globe web internet network global dns',
    ),
    (
      emoji: '🧭',
      name: 'Compass',
      category: .places,
      keywords: 'compass navigate route proxy direction',
    ),
    (
      emoji: '✈️',
      name: 'Airplane',
      category: .places,
      keywords: 'airplane flight travel remote cloud',
    ),
    (
      emoji: '🚂',
      name: 'Locomotive',
      category: .places,
      keywords: 'train railway rails express',
    ),
    (
      emoji: '⛵',
      name: 'Sailboat',
      category: .places,
      keywords: 'boat sail ship sea helm',
    ),
    (
      emoji: '⚓',
      name: 'Anchor',
      category: .places,
      keywords: 'anchor port harbor dock stable',
    ),
    // --- Objects & Symbols ---
    (
      emoji: '🔍',
      name: 'Magnifying Glass',
      category: .objects,
      keywords: 'search inspect trace debug audit',
    ),
    (
      emoji: '📊',
      name: 'Bar Chart',
      category: .objects,
      keywords: 'chart metrics stats telemetry grafana analytics',
    ),
    (
      emoji: '📈',
      name: 'Chart Increasing',
      category: .objects,
      keywords: 'graph monitor growth metrics perf',
    ),
    (
      emoji: '📋',
      name: 'Clipboard',
      category: .objects,
      keywords: 'clipboard logs notes tasks board',
    ),
    (
      emoji: '📁',
      name: 'File Folder',
      category: .objects,
      keywords: 'folder directory files repo workspace',
    ),
    (
      emoji: '📜',
      name: 'Scroll',
      category: .objects,
      keywords: 'scroll log script history transcript',
    ),
    (
      emoji: '🏷️',
      name: 'Label',
      category: .objects,
      keywords: 'tag label release version badge',
    ),
    (
      emoji: '📌',
      name: 'Pushpin',
      category: .objects,
      keywords: 'pin pinned sticky bookmark',
    ),
    (
      emoji: '🔔',
      name: 'Bell',
      category: .objects,
      keywords: 'bell alert notify chime alarm',
    ),
    (
      emoji: '🎵',
      name: 'Musical Note',
      category: .objects,
      keywords: 'music audio sound media',
    ),
    (
      emoji: '🎨',
      name: 'Artist Palette',
      category: .objects,
      keywords: 'palette shader art theme design ui',
    ),
    (
      emoji: '🎮',
      name: 'Video Game',
      category: .objects,
      keywords: 'game controller play gpu fun',
    ),
    (
      emoji: '🧠',
      name: 'Brain',
      category: .objects,
      keywords: 'brain ml llm ai compute think',
    ),
    (
      emoji: '🔬',
      name: 'Microscope',
      category: .objects,
      keywords: 'microscope profile benchmark inspect lab',
    ),
    (
      emoji: '🔭',
      name: 'Telescope',
      category: .objects,
      keywords: 'telescope observe observability trace remote',
    ),
    (
      emoji: '🧲',
      name: 'Magnet',
      category: .objects,
      keywords: 'magnet attract sync pull',
    ),
    (
      emoji: '🔮',
      name: 'Crystal Ball',
      category: .objects,
      keywords: 'crystal magic preview future',
    ),
    (
      emoji: '🏴‍☠️',
      name: 'Pirate Flag',
      category: .objects,
      keywords: 'pirate flag hackctf pentest security',
    ),
    (
      emoji: '🏁',
      name: 'Chequered Flag',
      category: .objects,
      keywords: 'flag finish race benchmark goal',
    ),
    (
      emoji: '🌈',
      name: 'Rainbow',
      category: .objects,
      keywords: 'rainbow color spectrum pride theme',
    ),
    (
      emoji: '☀️',
      name: 'Sun',
      category: .objects,
      keywords: 'sun light bright day warm',
    ),
    (
      emoji: '🌙',
      name: 'Crescent Moon',
      category: .objects,
      keywords: 'moon night dark sleep',
    ),
    (
      emoji: '❄️',
      name: 'Snowflake',
      category: .objects,
      keywords: 'snow freeze cold nix nixos immutable',
    ),
    (
      emoji: '🍀',
      name: 'Four Leaf Clover',
      category: .objects,
      keywords: 'clover luck green leaf',
    ),
  ];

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
