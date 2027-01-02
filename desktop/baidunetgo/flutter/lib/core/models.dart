/// 与 Go 后端交换的数据模型。字段名与 docs/FLUTTER.md 的 API 一致。
library;

/// 把 JSON 数字读成 int。
int asInt(Object? v, [int def = 0]) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? def;
  return def;
}

/// 把 JSON 数字读成 double。
double asDouble(Object? v, [double def = 0]) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v) ?? def;
  return def;
}

/// 把 JSON 读成 bool。
bool asBool(Object? v, [bool def = false]) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) return v == '1' || v.toLowerCase() == 'true';
  return def;
}

/// 读取字符串。
String asString(Object? v, [String def = '']) => v == null ? def : v.toString();

/// 读取列表。
List<Map<String, dynamic>> asMapList(Object? v) {
  if (v is List) {
    return v.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
  }
  return const [];
}

/// 把网络码率（bit/s，例如 ExoPlayer 的 bandwidth 估算）格式化成 KB/s、MB/s。
///
/// 未知或非正值返回空串。与界面里的文件大小一样按 1024 进一位，但只保留
/// 一位小数（100 以上不带小数），因为码率一直在跳，位数越少越好读。
String formatBps(num bitsPerSecond) {
  if (!bitsPerSecond.isFinite || bitsPerSecond <= 0) return '';
  var value = bitsPerSecond / 8; // 字节/秒
  const units = ['B/s', 'KB/s', 'MB/s', 'GB/s'];
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final digits = unit == 0 || value >= 100 ? 0 : 1;
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

/// 一个网盘文件或文件夹。
class BngFile {
  final String name;
  final String path;
  final bool isDir;
  final int size;
  final String md5;
  final int mtime;
  final int ctime;
  final String thumb;
  final int category;
  final int fsId;

  const BngFile({
    required this.name,
    required this.path,
    required this.isDir,
    this.size = 0,
    this.md5 = '',
    this.mtime = 0,
    this.ctime = 0,
    this.thumb = '',
    this.category = 0,
    this.fsId = 0,
  });

  factory BngFile.fromJson(Map<String, dynamic> j) => BngFile(
    name: asString(j['name']),
    path: asString(j['path']),
    isDir: asBool(j['isDir']),
    size: asInt(j['size']),
    md5: asString(j['md5']),
    mtime: asInt(j['mtime']),
    ctime: asInt(j['ctime']),
    thumb: asString(j['thumb']),
    category: asInt(j['category']),
    fsId: asInt(j['fsId']),
  );

  /// 扩展名（小写，带点）。
  String get ext {
    final i = name.lastIndexOf('.');
    return i < 0 ? '' : name.substring(i).toLowerCase();
  }

  /// 是否是图片（用于缩略图/预览）。
  bool get isImage => const {
    '.jpg',
    '.jpeg',
    '.png',
    '.gif',
    '.webp',
    '.bmp',
    '.avif',
    '.heic',
    '.heif',
    '.jpe',
    '.jfif',
    '.pjp',
    '.tif',
    '.tiff',
    '.svg',
  }.contains(ext);

  /// 是否是视频。
  bool get isVideo => const {
    '.mp4',
    '.mkv',
    '.mov',
    '.avi',
    '.flv',
    '.ts',
    '.m4v',
    '.webm',
    '.wmv',
  }.contains(ext);

  /// 是否是音频。
  bool get isAudio => const {
    '.mp3',
    '.wav',
    '.flac',
    '.ogg',
    '.m4a',
    '.aac',
    '.opus',
  }.contains(ext);

  /// 是否是文本（可预览）。
  bool get isText => const {
    '.txt',
    '.md',
    '.markdown',
    '.json',
    '.xml',
    '.yml',
    '.yaml',
    '.toml',
    '.ini',
    '.conf',
    '.csv',
    '.log',
    '.go',
    '.py',
    '.js',
    '.ts',
    '.c',
    '.h',
    '.cc',
    '.cpp',
    '.rs',
    '.java',
    '.kt',
    '.sh',
    '.css',
    '.html',
    '.htm',
    '.svg',
  }.contains(ext);

  /// 是否能在应用内预览（镜像 Go `/api/preview` 的分类：image → pdf →
  /// video → audio → text；大小限制是另一回事，tooLarge 仍算可预览格式）。
  bool get isPreviewable =>
      !isDir && (isImage || isVideo || isAudio || isText || ext == '.pdf');

  /// 图标种类。
  String get kind {
    if (isDir) return 'folder';
    if (isImage) return 'image';
    if (ext == '.pdf') return 'pdf';
    if (isVideo) return 'video';
    if (isAudio) return 'audio';
    if (const {'.zip', '.rar', '.7z', '.tar', '.gz', '.xz'}.contains(ext)) {
      return 'archive';
    }
    if (const {'.apk', '.exe', '.dmg', '.deb', '.rpm', '.pkg'}.contains(ext)) {
      return 'app';
    }
    if (isText) return 'text';
    return 'file';
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'path': path,
    'isDir': isDir,
    'size': size,
    'md5': md5,
    'mtime': mtime,
    'ctime': ctime,
    'thumb': thumb,
    'category': category,
    'fsId': fsId,
  };
}

/// 按文件名判断是否可在应用内预览；与 [BngFile.isPreviewable] 同一张扩展名表。
bool isPreviewableName(String name) {
  final i = name.lastIndexOf('.');
  if (i < 0) return false;
  return BngFile(name: name, path: name, isDir: false, size: 0).isPreviewable;
}

/// 登录的账户。
class UserInfo {
  final int uid;
  final String name;
  final String avatarUrl;
  final int vip;
  final String vipLabel;
  final String vipUntil;

  const UserInfo({
    this.uid = 0,
    this.name = '',
    this.avatarUrl = '',
    this.vip = 0,
    this.vipLabel = '',
    this.vipUntil = '',
  });

  factory UserInfo.fromJson(Map<String, dynamic> j) => UserInfo(
    uid: asInt(j['uid']),
    name: asString(j['name']),
    avatarUrl: asString(j['avatarUrl']),
    vip: asInt(j['vip']),
    vipLabel: asString(j['vipLabel']),
    vipUntil: asString(j['vipUntil']),
  );
}

/// 网盘空间。
class Quota {
  final int used;
  final int total;
  const Quota({this.used = 0, this.total = 0});

  factory Quota.fromJson(Map<String, dynamic> j) =>
      Quota(used: asInt(j['used']), total: asInt(j['total']));

  double get fraction => total <= 0 ? 0 : (used / total).clamp(0, 1);
}

/// 核心阶段。
enum CorePhase { booting, login, ready }

CorePhase phaseOf(String s) => switch (s) {
  'ready' => CorePhase.ready,
  'login' => CorePhase.login,
  _ => CorePhase.booting,
};

/// 后端状态。
class CoreStatus {
  final CorePhase phase;
  final bool fake;
  final String version;
  final String error;
  final UserInfo? user;
  final Quota? quota;

  const CoreStatus({
    this.phase = CorePhase.booting,
    this.fake = false,
    this.version = '',
    this.error = '',
    this.user,
    this.quota,
  });

  factory CoreStatus.fromJson(Map<String, dynamic> j) => CoreStatus(
    phase: phaseOf(asString(j['phase'])),
    fake: asBool(j['fake']),
    version: asString(j['version']),
    error: asString(j['error']),
    user: j['user'] is Map
        ? UserInfo.fromJson((j['user'] as Map).cast<String, dynamic>())
        : null,
    quota: j['quota'] is Map
        ? Quota.fromJson((j['quota'] as Map).cast<String, dynamic>())
        : null,
  );
}

/// 一个传输任务。
class TransferTask {
  final int id;
  final String kind; // download / upload
  final String state; // queued / running / paused / done / failed
  final String name;
  final String remote;
  final String local;
  final int size;
  final int done;
  final double speed;
  final String error;
  final int retries;

  const TransferTask({
    required this.id,
    required this.kind,
    required this.state,
    required this.name,
    this.remote = '',
    this.local = '',
    this.size = 0,
    this.done = 0,
    this.speed = 0,
    this.error = '',
    this.retries = 0,
  });

  factory TransferTask.fromJson(Map<String, dynamic> j) => TransferTask(
    id: asInt(j['id']),
    kind: asString(j['kind'], 'download'),
    state: asString(j['state'], 'queued'),
    name: asString(j['name']),
    remote: asString(j['remote']),
    local: asString(j['local']),
    size: asInt(j['size']),
    done: asInt(j['done']),
    speed: asDouble(j['speed']),
    error: asString(j['err']),
    retries: asInt(j['retries']),
  );

  bool get isDone => state == 'done';
  bool get isActive => state == 'running';
  bool get isQueued => state == 'queued';
  bool get isPaused => state == 'paused';
  bool get isFailed => state == 'failed';

  /// 还在队列里或正在跑：界面把它当"进行中的传输"。
  bool get isPending => isActive || isQueued || isPaused;
  double get progress => size <= 0 ? 0 : (done / size).clamp(0, 1);
}

/// 传输队列。
class TransferState {
  final List<TransferTask> tasks;
  final int down;
  final int up;
  final int queued;
  final double speed;

  /// 两个方向各自的速度；同时有下载和上传时界面分开显示。
  final double downSpeed;
  final double upSpeed;

  /// 生效中的传输设置：单任务连接数与两个方向的同时任务数。
  final int threads;
  final int uploadConns;
  final int parallelDown;
  final int parallelUp;

  const TransferState({
    this.tasks = const [],
    this.down = 0,
    this.up = 0,
    this.queued = 0,
    this.speed = 0,
    this.downSpeed = 0,
    this.upSpeed = 0,
    this.threads = 0,
    this.uploadConns = 0,
    this.parallelDown = 0,
    this.parallelUp = 0,
  });

  factory TransferState.fromJson(Map<String, dynamic> j) => TransferState(
    tasks: asMapList(j['tasks']).map(TransferTask.fromJson).toList(),
    down: asInt(j['down']),
    up: asInt(j['up']),
    queued: asInt(j['queued']),
    speed: asDouble(j['speed']),
    downSpeed: asDouble(j['down_speed']),
    upSpeed: asDouble(j['up_speed']),
    threads: asInt(j['threads']),
    uploadConns: asInt(j['upload_conns']),
    parallelDown: asInt(j['parallel_down']),
    parallelUp: asInt(j['parallel_up']),
  );

  int get active => down + up;
  bool get anyActive => active > 0 || queued > 0;

  /// 界面看得见的那些数：进度、速度、状态、错误。
  ///
  /// 后端每 50 ms 就可能推一次队列，两次之间常常只有千分位以下的差别；
  /// 签名不变就不必重画（手机上尤其重要：一次重画是整个界面树）。
  String get visibleSignature => [
    down,
    up,
    queued,
    downSpeed.round(),
    upSpeed.round(),
    for (final t in tasks)
      '${t.id}/${t.state}/${t.done}/${t.size}/${t.speed.round()}/${t.error}',
  ].join('|');
}

/// 备份并发数：同时比对 / 上传的文件数（对应 `backup.parallel`）。
const int backupParallelDefault = 2;

/// 备份线程数：单个文件上传的分片连接数（对应 `backup.threads`）。
const int backupThreadsDefault = 4;

/// 备份并发数 / 线程数的上限，与 Go 核心的 `MaxParallel` 一致。
const int backupMaxParallel = 16;

/// 设置：保存为后端读写的原始 JSON，界面按需读写其中的键。
class AppSettings {
  final Map<String, dynamic> raw;
  const AppSettings(this.raw);

  factory AppSettings.fromJson(Map<String, dynamic> j) => AppSettings(j);

  Map<String, dynamic> toJson() => raw;

  T read<T>(String key, T def) {
    final v = raw[key];
    if (v is T) return v;
    if (T == int) return asInt(v, def as int) as T;
    if (T == bool) return asBool(v, def as bool) as T;
    if (T == double) return asDouble(v, def as double) as T;
    if (T == String) return asString(v, def as String) as T;
    return def;
  }

  AppSettings withValue(String key, Object? value) {
    final next = Map<String, dynamic>.of(raw);
    if (value == null) {
      next.remove(key);
    } else {
      next[key] = value;
    }
    return AppSettings(next);
  }

  String get downloadDir => asString(raw['download_dir']);
  String get downloadTreeUri => asString(raw['download_tree_uri']);
  String get downloadTreeName => asString(raw['download_tree_name']);
  int get threads => asInt(raw['threads']);
  int get parallel => asInt(raw['parallel']);

  /// 同时下载 / 上传的任务数：各自优先，旧设置里只有 `parallel` 时回落到它，
  /// 都没有时是后端的默认值 2。
  int get parallelDown {
    final own = asInt(raw['parallel_download']);
    if (own > 0) return own;
    final shared = asInt(raw['parallel']);
    return shared > 0 ? shared : 2;
  }

  int get parallelUp {
    final own = asInt(raw['parallel_upload']);
    if (own > 0) return own;
    final shared = asInt(raw['parallel']);
    return shared > 0 ? shared : 2;
  }

  int get upload => asInt(raw['upload']);
  int get previewMb => asInt(raw['preview_mb']);
  int get downLimit => asInt(raw['down_limit']);
  int get upLimit => asInt(raw['up_limit']);
  String get accentColor => asString(raw['accent_color']);
  bool get autoUpdate =>
      raw['auto_update'] == null || asBool(raw['auto_update']);
  String get updateUrl => asString(raw['update_url']);

  /// 缺键（旧设置文件）读成开启：这三个开关默认都是「按省流量 / 省电来」。
  bool get lowestOnCellular =>
      raw['lowest_on_cellular'] == null || asBool(raw['lowest_on_cellular']);
  bool get wifiOnly => raw['wifi_only'] == null || asBool(raw['wifi_only']);
  bool get noBackupOnPowerSave =>
      raw['no_backup_on_power_save'] == null ||
      asBool(raw['no_backup_on_power_save']);

  Map<String, dynamic> get backup => (raw['backup'] is Map)
      ? (raw['backup'] as Map).cast<String, dynamic>()
      : const {};
  bool get backupAuto => asBool(backup['auto']);
  int get backupInterval => asInt(backup['interval']);
  bool get backupEncrypt => asBool(backup['encrypt']);
  String get backupEncryptMode {
    final m = asString(backup['encrypt_mode']);
    return (m == 'keys' || m == 'both') ? m : 'passphrase';
  }

  bool get backupSign => asBool(backup['sign']);
  String get backupDest => asString(backup['dest']);
  List<Map<String, dynamic>> get backupFolders => asMapList(backup['folders']);

  /// 备份并发数：同时比对 / 上传的文件数；缺键 / 0 回退默认 2，范围 1..16。
  int get backupParallel => _backupTuning('parallel', backupParallelDefault);

  /// 备份线程数：单个文件上传的分片连接数；缺键 / 0 回退默认 4，范围 1..16。
  int get backupThreads => _backupTuning('threads', backupThreadsDefault);

  int _backupTuning(String key, int fallback) {
    final v = asInt(backup[key]);
    if (v <= 0) return fallback;
    return v.clamp(1, backupMaxParallel).toInt();
  }
}

/// 备份进度。
class BackupProgress {
  final String folder;
  final String file;
  final String remote;
  final int done;
  final int total;
  final int files;
  final int uploaded;
  final int skipped;
  final int failed;
  final bool encrypted;

  /// 当前阶段的机器名（`index` / `scan` / `hash` / `upload` / `compare` /
  /// `wait`），旧后端不给就是空串。
  final String phase;

  /// 阶段的说明文字（后端写好的中文，例如「正在读取云端备份目录」）。
  final String note;

  const BackupProgress({
    this.folder = '',
    this.file = '',
    this.remote = '',
    this.done = 0,
    this.total = 0,
    this.files = 0,
    this.uploaded = 0,
    this.skipped = 0,
    this.failed = 0,
    this.encrypted = false,
    this.phase = '',
    this.note = '',
  });

  factory BackupProgress.fromJson(Map<String, dynamic> j) => BackupProgress(
    folder: asString(j['folder']),
    file: asString(j['file']),
    remote: asString(j['remote']),
    done: asInt(j['done']),
    total: asInt(j['total']),
    files: asInt(j['files']),
    uploaded: asInt(j['uploaded']),
    skipped: asInt(j['skipped']),
    failed: asInt(j['failed']),
    encrypted: asBool(j['encrypted']),
    phase: asString(j['phase']),
    note: asString(j['note']),
  );

  double get fileProgress => total <= 0 ? 0 : (done / total).clamp(0, 1);
}

/// 备份里正在上传的一个文件。
///
/// 备份的上传不进传输队列，而且是并发的（上限是设置里的「同时上传数」），
/// 所以 `BackupStatus.files` 会同时有好几条，传完 / 失败就从数组里消失。
class BackupFileProgress {
  /// 备份的文件夹名（`照片`、`相册`……）。
  final String folder;

  /// 相对备份文件夹的路径，可能带 `/`。
  final String file;

  /// 完整网盘路径。
  final String remote;

  /// 已传字节数。
  final int done;

  /// 总字节数；加密备份时是密文大小。
  final int total;

  /// 这个文件自己的速度（字节/秒），可能为 0。
  final double speed;

  /// 这次备份是否加密（此时 [total] 是密文大小）。
  final bool encrypted;

  /// 这个文件走到哪一步了：`hashing` / `uploading` / `skipped` / `failed`，
  /// 用户单独暂停 / 取消某个文件后是 `paused` / `canceled`。
  /// 旧后端不给就是空串，按「正在上传」处理。
  final String state;

  /// 当前状态的说明（「正在算本机 MD5」「内容未变，跳过」「网络错误」……）。
  final String note;

  const BackupFileProgress({
    this.folder = '',
    this.file = '',
    this.remote = '',
    this.done = 0,
    this.total = 0,
    this.speed = 0,
    this.encrypted = false,
    this.state = '',
    this.note = '',
  });

  factory BackupFileProgress.fromJson(Map<String, dynamic> j) =>
      BackupFileProgress(
        folder: asString(j['folder']),
        file: asString(j['file']),
        remote: asString(j['remote']),
        done: asInt(j['done']),
        total: asInt(j['total']),
        speed: asDouble(j['speed']),
        encrypted: asBool(j['encrypted']),
        state: asString(j['state']),
        note: asString(j['note']),
      );

  double get progress => total <= 0 ? 0 : (done / total).clamp(0.0, 1.0);

  /// 只给文件名：`file` 是相对路径，取最后一段；为空时用 `remote` 兜底。
  String get name {
    final path = file.isNotEmpty ? file : remote;
    if (path.isEmpty) return '';
    final cut = path.lastIndexOf(RegExp(r'[/\\]'));
    return cut < 0 ? path : path.substring(cut + 1);
  }
}

/// 备份用的一把密钥。
class BackupKey {
  final String id;
  final String name;
  final String email;

  /// 完整大写 hex 指纹；旧后端可能不返回。
  final String fingerprint;

  /// 用户自定义名称，区别于密钥自带的 User ID 姓名。
  final String label;

  /// 是否信任该密钥；不信任的密钥不能用于签名。
  final bool trusted;

  /// 是否具备签名能力。
  final bool canSign;

  /// 是否为当前选中的签名密钥。
  final bool selected;
  const BackupKey({
    this.id = '',
    this.name = '',
    this.email = '',
    this.fingerprint = '',
    this.label = '',
    this.trusted = true,
    this.canSign = true,
    this.selected = false,
  });

  factory BackupKey.fromJson(Map<String, dynamic> j) => BackupKey(
    id: asString(j['id']),
    name: asString(j['name']),
    email: asString(j['email']),
    fingerprint: asString(j['fingerprint']),
    label: asString(j['label']),
    trusted: asBool(j['trusted'], true),
    canSign: asBool(j['canSign'], true),
    selected: asBool(j['selected']),
  );

  /// 界面显示名：用户名称 > 密钥自带姓名 > 邮箱 > 指纹后 8 位 > 短 ID。
  String get displayName {
    final customLabel = label.trim();
    if (customLabel.isNotEmpty) return customLabel;
    final userName = name.trim();
    final userEmail = email.trim();
    if (userName.isNotEmpty) {
      if (userEmail.isEmpty ||
          userName.toLowerCase().contains(userEmail.toLowerCase())) {
        return userName;
      }
      return '$userName <$userEmail>';
    }
    if (userEmail.isNotEmpty) return userEmail;
    final fp = fingerprint.trim();
    if (fp.isNotEmpty) {
      return fp.length <= 8 ? fp : fp.substring(fp.length - 8);
    }
    return id.trim().isEmpty ? '未命名密钥' : id.trim();
  }
}

/// 备份页状态。
class BackupStatus {
  final bool running;

  /// 备份被用户暂停：还在跑，但暂时不传新文件（已传的不会重来）。
  final bool paused;

  /// 当前阶段：`index` / `scan` / `hash` / `upload` / `compare` / `wait`；
  /// 旧后端不给就是空串（此时不显示阶段行）。
  final String phase;

  /// 阶段的说明文字（后端写好的中文；为空时界面按 [phase] 给默认名）。
  final String note;

  /// 当前阶段已经持续了多少秒，用于说明「卡在这一步多久了」。
  final int phaseSeconds;
  final BackupProgress progress;

  /// 当前正在上传的文件（并发，最多「同时上传数」条）；没在跑时为空。
  final List<BackupFileProgress> files;

  /// 这一轮备份计划处理多少个文件（扫描完才有数）；旧后端不给就是 0。
  final int plan;

  /// 还要处理多少个文件：暂停中的文件也算，被取消 / 跳过 / 失败的不算。
  /// 旧后端不给就是 0，此时界面不显示「剩余 N 项」。
  final int remaining;

  /// 当前所有正在上传的备份文件的聚合上传速度（字节/秒）；旧后端不给就是 0。
  final double speed;
  final String lastRun;
  final int uploaded;
  final int skipped;
  final int failed;
  final String lastError;
  final List<String> errors;
  final int conflicts;

  /// 当前挂起、等用户选择的冲突（含本地冲突缓存恢复的）；旧后端不给就是空。
  final List<BackupConflict> pendingConflicts;

  /// 当前等待冲突回答的 run ID（回答 `/api/backup/conflicts` 时带上）；旧后端
  /// 不给就是 0。
  final int conflictRunId;
  final String nextRun;

  /// 自动备份此刻为什么被跳过：`mobile`（移动流量 + 流量下不自动备份）或
  /// `power-save`（省电模式 + 省电下不自动备份）；空串表示没被跳过（或没有
  /// 配置自动备份）。手动备份不受影响。
  final String autoBlocked;
  final int entries;
  final bool passSet;
  final List<BackupKey> recipients;

  /// 已导入的签名私钥；旧后端可能只返回 [signer]。
  final List<BackupKey> signers;
  final BackupKey? signer;

  const BackupStatus({
    this.running = false,
    this.paused = false,
    this.phase = '',
    this.note = '',
    this.phaseSeconds = 0,
    this.progress = const BackupProgress(),
    this.files = const [],
    this.plan = 0,
    this.remaining = 0,
    double? speed,
    double? uploadSpeed,
    this.lastRun = '',
    this.uploaded = 0,
    this.skipped = 0,
    this.failed = 0,
    this.lastError = '',
    this.errors = const [],
    this.conflicts = 0,
    this.pendingConflicts = const [],
    this.conflictRunId = 0,
    this.nextRun = '',
    this.autoBlocked = '',
    this.entries = 0,
    this.passSet = false,
    this.recipients = const [],
    this.signers = const [],
    this.signer,
  }) : speed = (speed != null && speed != 0)
           ? speed
           : (uploadSpeed ?? speed ?? 0);

  factory BackupStatus.fromJson(Map<String, dynamic> j) {
    final rawSigners = j['signers'];
    final parsedSigners = asMapList(rawSigners)
        .map(BackupKey.fromJson)
        .toList();
    final signer = j['signer'] is Map
        ? BackupKey.fromJson((j['signer'] as Map).cast<String, dynamic>())
        : null;
    return BackupStatus(
      running: asBool(j['running']),
      paused: asBool(j['paused']),
      // 这三个后端放在 BackupStatus 顶层（不在 progress 里）。
      phase: asString(j['phase']),
      note: asString(j['note']),
      phaseSeconds: asInt(j['phaseSeconds']),
      progress: j['progress'] is Map
          ? BackupProgress.fromJson(
              (j['progress'] as Map).cast<String, dynamic>(),
            )
          : const BackupProgress(),
      files: asMapList(j['files']).map(BackupFileProgress.fromJson).toList(),
      plan: asInt(j['plan']),
      remaining: asInt(j['remaining']),
      speed: asDouble(j['speed']) != 0
          ? asDouble(j['speed'])
          : asDouble(j['uploadSpeed']),
      lastRun: asString(j['lastRun']),
      uploaded: asInt(j['uploaded']),
      skipped: asInt(j['skipped']),
      failed: asInt(j['failed']),
      lastError: asString(j['lastError']),
      errors:
          (j['errors'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      conflicts: asInt(j['conflicts']),
      pendingConflicts: asMapList(j['pendingConflicts'])
          .map(BackupConflict.fromJson)
          .toList(),
      conflictRunId: asInt(j['conflictRunId']),
      nextRun: asString(j['nextRun']),
      autoBlocked: asString(j['autoBlocked']),
      entries: asInt(j['entries']),
      passSet: asBool(j['passSet']),
      recipients: asMapList(j['recipients']).map(BackupKey.fromJson).toList(),
      signers: rawSigners == null && signer != null
          ? <BackupKey>[signer]
          : parsedSigners,
      signer: signer,
    );
  }

  /// 备份此刻的聚合上传速度（字节/秒）。
  ///
  /// 优先用后端顶层 `speed`；老后端 / 某些阶段它没给（0）时，回退到把
  /// `files` 里正在上传的文件速度加起来（旧后端没有 `state`，也按上传中算）。
  double get uploadSpeed {
    if (speed.isFinite && speed > 0) return speed;
    var sum = 0.0;
    for (final f in files) {
      if (!f.speed.isFinite || f.speed <= 0) continue;
      if (f.state == 'uploading' || f.state.isEmpty) sum += f.speed;
    }
    return sum;
  }
}

/// 备份冲突。
class BackupConflict {
  final String folder;
  final String local;
  final String rel;
  final String remote;
  final int localSize;
  final int remoteSize;

  /// 两边文件的修改时间（RFC3339；平台或网盘不说就是空串）。
  final String localMod;
  final String remoteMod;

  /// 两边文件的创建时间（RFC3339；平台或网盘不说就是空串）。
  final String localCreated;
  final String remoteCreated;
  final String localMd5;
  final String remoteMd5;
  final bool encrypted;
  const BackupConflict({
    this.folder = '',
    this.local = '',
    this.rel = '',
    this.remote = '',
    this.localSize = 0,
    this.remoteSize = 0,
    this.localMod = '',
    this.remoteMod = '',
    this.localCreated = '',
    this.remoteCreated = '',
    this.localMd5 = '',
    this.remoteMd5 = '',
    this.encrypted = false,
  });

  factory BackupConflict.fromJson(Map<String, dynamic> j) => BackupConflict(
    folder: asString(j['folder']),
    local: asString(j['local']),
    rel: asString(j['rel']),
    remote: asString(j['remote']),
    localSize: asInt(j['localSize']),
    remoteSize: asInt(j['remoteSize']),
    localMod: asString(j['localMod']),
    remoteMod: asString(j['remoteMod']),
    localCreated: asString(j['localCreated']),
    remoteCreated: asString(j['remoteCreated']),
    localMd5: asString(j['localMd5']),
    remoteMd5: asString(j['remoteMd5']),
    encrypted: asBool(j['encrypted']),
  );

  /// 两边 MD5 一致（内容完全一样）。加密备份时云端存的是密文，和本机明文的
  /// MD5 本来就不可能相等，所以加密时不提示。比较忽略大小写与首尾空白。
  bool get sameMd5 =>
      !encrypted &&
      localMd5.trim().isNotEmpty &&
      remoteMd5.trim().isNotEmpty &&
      localMd5.trim().toLowerCase() == remoteMd5.trim().toLowerCase();
}

/// 查重的一组重复文件。
class DedupGroup {
  final int size;
  final String md5;
  final int reclaim;
  final List<BngFile> files;
  const DedupGroup({
    this.size = 0,
    this.md5 = '',
    this.reclaim = 0,
    this.files = const [],
  });

  factory DedupGroup.fromJson(Map<String, dynamic> j) => DedupGroup(
    size: asInt(j['size']),
    md5: asString(j['md5']),
    reclaim: asInt(j['reclaim']),
    files: asMapList(j['files']).map(BngFile.fromJson).toList(),
  );

  String get key => '$size:$md5';
}

/// 查重页状态。
class DedupStatus {
  final bool running;
  final int dirs;
  final int files;
  final int skipped;
  final int failed;
  final bool truncated;
  final bool stale;

  /// 当前结果来自本地缓存（本次启动后没有重新扫描）；右上角提示当前使用缓存。
  final bool cached;
  final String root;
  final String scannedAt;
  final int reclaim;
  final List<DedupGroup> groups;

  const DedupStatus({
    this.running = false,
    this.dirs = 0,
    this.files = 0,
    this.skipped = 0,
    this.failed = 0,
    this.truncated = false,
    this.stale = false,
    this.cached = false,
    this.root = '/',
    this.scannedAt = '',
    this.reclaim = 0,
    this.groups = const [],
  });

  factory DedupStatus.fromJson(Map<String, dynamic> j) => DedupStatus(
    running: asBool(j['running']),
    dirs: asInt(j['dirs']),
    files: asInt(j['files']),
    skipped: asInt(j['skipped']),
    failed: asInt(j['failed']),
    truncated: asBool(j['truncated']),
    stale: asBool(j['stale']),
    cached: asBool(j['cached']),
    root: asString(j['root'], '/'),
    scannedAt: asString(j['scannedAt']),
    reclaim: asInt(j['reclaim']),
    groups: asMapList(j['groups']).map(DedupGroup.fromJson).toList(),
  );
}

/// 预览结果。
class PreviewInfo {
  final String kind;
  final String url;
  final String text;
  final bool tooLarge;
  final int size;
  final String name;
  final String mime;

  const PreviewInfo({
    this.kind = 'other',
    this.url = '',
    this.text = '',
    this.tooLarge = false,
    this.size = 0,
    this.name = '',
    this.mime = '',
  });

  factory PreviewInfo.fromJson(Map<String, dynamic> j) => PreviewInfo(
    kind: asString(j['kind'], 'other'),
    url: asString(j['url']),
    text: asString(j['text']),
    tooLarge: asBool(j['tooLarge']),
    size: asInt(j['size']),
    name: asString(j['name']),
    mime: asString(j['mime']),
  );
}

/// 一次预览（文本 / PDF）的进度，来自 GET /api/preview/progress?path=…。
///
/// 轮询接口：核心在内存里记录最近一次预览的下载与解析进度，不会因为轮询
/// 而重新开始下载。未知或已过期的路径返回 phase 为空的全零值。
class PreviewProgress {
  /// 被预览的网盘路径（后端响应里没有这个字段，由请求方填入）。
  final String path;

  /// fetching（从网盘取文件）/ parsing（PDF 解析）/ ready / error / 空。
  final String phase;
  final int done;
  final int total;

  /// 字节/秒。
  final double speed;

  /// 0..100。
  final double percent;

  /// 已用时（秒）。
  final double elapsed;
  final String error;

  const PreviewProgress({
    this.path = '',
    this.phase = '',
    this.done = 0,
    this.total = 0,
    this.speed = 0,
    this.percent = 0,
    this.elapsed = 0,
    this.error = '',
  });

  factory PreviewProgress.fromJson(
    Map<String, dynamic> j, {
    String path = '',
  }) => PreviewProgress(
    path: path,
    phase: asString(j['phase']),
    done: asInt(j['done']),
    total: asInt(j['total']),
    speed: asDouble(j['speed']),
    percent: asDouble(j['percent']),
    elapsed: asDouble(j['elapsed']),
    error: asString(j['error']),
  );

  bool get isFetching => phase == 'fetching';
  bool get isParsing => phase == 'parsing';
  bool get isReady => phase == 'ready';
  bool get isFailed => phase == 'error';
  bool get active => isFetching || isParsing;

  /// 0..1 的比例（percent 已经是 0..100）。
  double get fraction => percent <= 0 ? 0 : (percent / 100).clamp(0, 1);
}

/// 一次搜索的结果和它来自哪里，来自 GET /api/search。
class SearchOutcome {
  final List<BngFile> files;
  final bool more;

  /// cache（本地目录缓存）或 netdisk（实时请求网盘）。
  final String source;

  /// 本地目录缓存里已经索引的文件数。
  final int indexed;

  /// 是否正在后台建索引。
  final bool indexing;

  /// 本地缓存是否已经过期（网盘有变动，正在重新抓取）。
  final bool stale;

  /// 本地缓存的抓取时间（RFC3339），未知为空串。
  final String crawledAt;

  const SearchOutcome({
    this.files = const [],
    this.more = false,
    this.source = 'netdisk',
    this.indexed = 0,
    this.indexing = false,
    this.stale = false,
    this.crawledAt = '',
  });

  factory SearchOutcome.fromJson(Map<String, dynamic> j) => SearchOutcome(
    files: asMapList(j['files']).map(BngFile.fromJson).toList(),
    more: asBool(j['more']),
    source: asString(j['source'], 'netdisk'),
    indexed: asInt(j['indexed']),
    indexing: asBool(j['indexing']),
    stale: asBool(j['stale']),
    crawledAt: asString(j['crawledAt']),
  );

  bool get fromCache => source == 'cache';
}

/// 目录索引（搜索缓存）的状态，来自 GET/POST /api/index 与 SSE `index` 事件。
class IndexStatus {
  final bool running;
  final bool complete;
  final bool stale;
  final int dirs;
  final int files;

  /// RFC3339 的抓取时间，未知为空串。
  final String crawledAt;
  final bool truncated;
  final String error;

  const IndexStatus({
    this.running = false,
    this.complete = false,
    this.stale = false,
    this.dirs = 0,
    this.files = 0,
    this.crawledAt = '',
    this.truncated = false,
    this.error = '',
  });

  factory IndexStatus.fromJson(Map<String, dynamic> j) => IndexStatus(
    running: asBool(j['running']),
    complete: asBool(j['complete']),
    stale: asBool(j['stale']),
    dirs: asInt(j['dirs']),
    files: asInt(j['files']),
    crawledAt: asString(j['crawledAt']),
    truncated: asBool(j['truncated']),
    error: asString(j['error']),
  );
}

/// 一个可播放的画质。
class VideoQuality {
  final String type;
  final String label;
  final String url;
  const VideoQuality({this.type = '', this.label = '', this.url = ''});

  factory VideoQuality.fromJson(Map<String, dynamic> j) => VideoQuality(
    type: asString(j['type']),
    label: asString(j['label']),
    url: asString(j['url']),
  );
}

/// 分享链接。
class ShareItem {
  final int id;
  final String link;
  final String path;
  final bool expired;
  final int views;
  final int expires;
  const ShareItem({
    this.id = 0,
    this.link = '',
    this.path = '',
    this.expired = false,
    this.views = 0,
    this.expires = 0,
  });

  factory ShareItem.fromJson(Map<String, dynamic> j) => ShareItem(
    id: asInt(j['id']),
    link: asString(j['link']),
    path: asString(j['path']),
    expired: asBool(j['expired']),
    views: asInt(j['views']),
    expires: asInt(j['expires']),
  );
}

/// 打开的一条别人的分享。
class OpenedShare {
  final String token;
  final String link;
  final String owner;
  final String avatar;
  final List<BngFile> files;
  const OpenedShare({
    this.token = '',
    this.link = '',
    this.owner = '',
    this.avatar = '',
    this.files = const [],
  });

  factory OpenedShare.fromJson(Map<String, dynamic> j) => OpenedShare(
    token: asString(j['token']),
    link: asString(j['link']),
    owner: asString(j['owner']),
    avatar: asString(j['avatar']),
    files: asMapList(j['files']).map(BngFile.fromJson).toList(),
  );
}

/// 离线下载任务。
class OfflineTask {
  final int id;
  final String name;
  final String source;
  final String savePath;
  final int size;
  final int status;
  final String statusText;
  const OfflineTask({
    this.id = 0,
    this.name = '',
    this.source = '',
    this.savePath = '',
    this.size = 0,
    this.status = 0,
    this.statusText = '',
  });

  factory OfflineTask.fromJson(Map<String, dynamic> j) => OfflineTask(
    id: asInt(j['id']),
    name: asString(j['name']),
    source: asString(j['source']),
    savePath: asString(j['savePath']),
    size: asInt(j['size']),
    status: asInt(j['status']),
    statusText: asString(j['statusText']),
  );
}

/// 回收站条目。
class RecycledItem {
  final BngFile file;
  final int leftDays;
  final int id;
  const RecycledItem({required this.file, this.leftDays = 0, this.id = 0});

  factory RecycledItem.fromJson(Map<String, dynamic> j) => RecycledItem(
    file: BngFile.fromJson(j),
    leftDays: asInt(j['leftDays']),
    id: asInt(j['id']),
  );
}

/// 更新信息。
class UpdateInfo {
  final String current;
  final String latest;
  final String notes;
  final bool newer;
  final bool canInstall;
  final String url;
  const UpdateInfo({
    this.current = '',
    this.latest = '',
    this.notes = '',
    this.newer = false,
    this.canInstall = false,
    this.url = '',
  });

  factory UpdateInfo.fromJson(Map<String, dynamic> j) => UpdateInfo(
    current: asString(j['current']),
    latest: asString(j['latest']),
    notes: asString(j['notes']),
    newer: asBool(j['newer']),
    canInstall: asBool(j['canInstall']),
    url: asString(j['url']),
  );
}

/// PDF 文档的页信息。
class PdfDoc {
  final int count;
  final List<List<double>> pages;
  const PdfDoc({this.count = 0, this.pages = const []});

  factory PdfDoc.fromJson(Map<String, dynamic> j) => PdfDoc(
    count: asInt(j['count']),
    pages: (j['pages'] as List? ?? const [])
        .whereType<List>()
        .map((p) => p.map((e) => asDouble(e)).toList())
        .toList(),
  );
}

/// 本机的一个目录（桌面端选择备份/下载位置用）。
class LocalDir {
  final String name;
  final String path;
  const LocalDir({this.name = '', this.path = ''});

  factory LocalDir.fromJson(Map<String, dynamic> j) =>
      LocalDir(name: asString(j['name']), path: asString(j['path']));
}

/// 本机目录列表。
class LocalListing {
  final String path;
  final String parent;
  final List<LocalDir> dirs;
  final List<LocalDir> files;
  final List<LocalDir> places;
  const LocalListing({
    this.path = '',
    this.parent = '',
    this.dirs = const [],
    this.files = const [],
    this.places = const [],
  });

  factory LocalListing.fromJson(Map<String, dynamic> j) => LocalListing(
    path: asString(j['path']),
    parent: asString(j['parent']),
    dirs: asMapList(j['dirs']).map(LocalDir.fromJson).toList(),
    files: asMapList(j['files']).map(LocalDir.fromJson).toList(),
    places: asMapList(j['places']).map(LocalDir.fromJson).toList(),
  );
}

/// 后端返回的错误。
class ApiException implements Exception {
  final String message;
  final int statusCode;
  const ApiException(this.message, [this.statusCode = 0]);

  @override
  String toString() => message;
}

/// 一条 SSE 事件。
class ApiEvent {
  final String type;
  final Map<String, dynamic> data;
  const ApiEvent(this.type, this.data);
}

/// 队列里的一项（文件或搜索命中）。
class ListingState {
  final String dir;
  final List<BngFile> files;
  final bool loading;
  final String error;

  const ListingState({
    this.dir = '/',
    this.files = const [],
    this.loading = false,
    this.error = '',
  });

  ListingState copyWith({
    String? dir,
    List<BngFile>? files,
    bool? loading,
    String? error,
  }) => ListingState(
    dir: dir ?? this.dir,
    files: files ?? this.files,
    loading: loading ?? this.loading,
    error: error ?? this.error,
  );
}
