/// What kind of value a field holds.
enum FieldKind { text, integer, number, boolean, choice, props, list }

/// One setting of a form, as the system describes it.
///
/// Proxmox forms are read from the server's own API description, so a form
/// has every setting its version knows. Other systems write these by hand.
class FieldSpec {
  const FieldSpec(
    this.name, {
    this.kind = FieldKind.text,
    this.label,
    this.help = '',
    this.more = '',
    this.optional = true,
    this.fallback,
    this.options = const [],
    this.optionLabels = const {},
    this.min,
    this.max,
    this.format = '',
    this.parts = const [],
    this.defaultKey = false,
    this.alias,
    this.keyAlias,
    this.secret = false,
    this.multiline = false,
    this.item,
    this.types = const [],
    this.requires,
    this.hint,
    this.pattern,
    this.readOnly = false,
  });

  /// Its name in the API. `net[n]` stands for net0, net1 and so on.
  final String name;
  final FieldKind kind;

  /// Words for it, or null to make them from [name].
  final String? label;

  /// What it does, in a sentence.
  final String help;

  /// The long version.
  final String more;
  final bool optional;

  /// What the system uses when nothing is given.
  final Object? fallback;
  final List<String> options;
  final Map<String, String> optionLabels;
  final num? min;
  final num? max;

  /// What the text names, like `pve-node`: decides what can be picked.
  final String format;

  /// The parts of a `key=value,key=value` text.
  final List<FieldSpec> parts;

  /// The part that may be written without its key.
  final bool defaultKey;

  /// Another name of the part [alias].
  final String? alias;
  final String? keyAlias;
  final bool secret;
  final bool multiline;

  /// What each entry of a list is.
  final FieldSpec? item;

  /// The types of object that have it, or empty for all.
  final List<String> types;
  final String? requires;
  final String? hint;
  final String? pattern;
  final bool readOnly;

  /// Its value is the number of something with a name, so the name is shown.
  bool get namesThings => const {
    'tag',
    'user',
    'team',
    'registry',
    'environment',
    'environment-group',
    'edge-group',
    'source',
  }.contains(format);

  bool get indexed => name.endsWith('[n]');
  String get base => indexed ? name.substring(0, name.length - 3) : name;

  String get title => label ?? words(base);

  FieldSpec copyWith({
    String? name,
    FieldKind? kind,
    String? label,
    String? help,
    bool? optional,
    Object? fallback,
    List<String>? options,
    Map<String, String>? optionLabels,
    String? format,
    List<FieldSpec>? parts,
    bool? secret,
    bool? multiline,
    List<String>? types,
    String? hint,
    bool? readOnly,
  }) => FieldSpec(
    name ?? this.name,
    kind: kind ?? this.kind,
    label: label ?? this.label,
    help: help ?? this.help,
    more: more,
    optional: optional ?? this.optional,
    fallback: fallback ?? this.fallback,
    options: options ?? this.options,
    optionLabels: optionLabels ?? this.optionLabels,
    min: min,
    max: max,
    format: format ?? this.format,
    parts: parts ?? this.parts,
    defaultKey: defaultKey,
    alias: alias,
    keyAlias: keyAlias,
    secret: secret ?? this.secret,
    multiline: multiline ?? this.multiline,
    item: item,
    types: types ?? this.types,
    requires: requires,
    hint: hint ?? this.hint,
    pattern: pattern,
    readOnly: readOnly ?? this.readOnly,
  );

  /// `mac-filter` and `backup_id` as words: "MAC filter", "Backup ID".
  static String words(String name) {
    final known = _labels[name];
    if (known != null) return known;
    final parts = name
        .replaceAllMapped(RegExp('([a-z0-9])([A-Z])'), (m) => '${m[1]} ${m[2]}')
        .split(RegExp('[-_ ]+'))
        .where((w) => w.isNotEmpty);
    final out = <String>[];
    for (final (i, w) in parts.indexed) {
      final l = w.toLowerCase();
      out.add(
        _short[l] ??
            (i == 0
                ? '${w[0].toUpperCase()}${w.substring(1)}'
                : (w == w.toUpperCase() && w.length > 1 ? w : w.toLowerCase())),
      );
    }
    return out.join(' ');
  }

  static const _short = {
    'id': 'ID',
    'ids': 'IDs',
    'ip': 'IP',
    'ip6': 'IPv6',
    'ip4': 'IPv4',
    'ipv4': 'IPv4',
    'ipv6': 'IPv6',
    'cpu': 'CPU',
    'cpus': 'CPUs',
    'ram': 'RAM',
    'vm': 'VM',
    'vmid': 'VM ID',
    'mac': 'MAC',
    'macaddr': 'MAC address',
    'ha': 'HA',
    'acl': 'ACL',
    'acme': 'ACME',
    'dns': 'DNS',
    'dhcp': 'DHCP',
    'url': 'URL',
    'tls': 'TLS',
    'ssl': 'SSL',
    'ssh': 'SSH',
    'nfs': 'NFS',
    'smb': 'SMB',
    'cifs': 'CIFS',
    'zfs': 'ZFS',
    'lvm': 'LVM',
    'iscsi': 'iSCSI',
    'scsi': 'SCSI',
    'nvme': 'NVMe',
    'usb': 'USB',
    'pci': 'PCI',
    'osd': 'OSD',
    'mtu': 'MTU',
    'vlan': 'VLAN',
    'vxlan': 'VXLAN',
    'vrf': 'VRF',
    'bgp': 'BGP',
    'asn': 'ASN',
    'evpn': 'EVPN',
    'pbs': 'PBS',
    'pve': 'PVE',
    'pdm': 'PDM',
    'pg': 'PG',
    'nic': 'network card',
    'tfa': 'two-factor',
    'gc': 'GC',
    'numa': 'NUMA',
    'kvm': 'KVM',
    'bios': 'BIOS',
    'efi': 'EFI',
    'tpm': 'TPM',
    'http': 'HTTP',
    'https': 'HTTPS',
    'api': 'API',
    'json': 'JSON',
    'ldap': 'LDAP',
    'ad': 'AD',
    'dn': 'DN',
    'tcp': 'TCP',
    'udp': 'UDP',
    'ndp': 'NDP',
    'syn': 'SYN',
    'rss': 'RSS',
    'wwid': 'WWID',
    'csi': 'CSI',
    's3': 'S3',
  };

  static const _labels = {
    'vmid': 'ID',
    'ostype': 'Operating system',
    'hostname': 'Host name',
    'onboot': 'Start at boot',
    'scsihw': 'SCSI controller',
    'cputype': 'Type',
    'ns': 'Namespace',
    'maxfiles': 'Backups to keep',
    'firstname': 'First name',
    'lastname': 'Last name',
    'userid': 'User',
    'groupid': 'Group',
    'poolid': 'Pool',
    'roleid': 'Role',
    'tokenid': 'Token name',
    'privs': 'Privileges',
    'privsep': 'Own permissions only',
    'keyboard': 'Keyboard layout',
    'krbd': 'KRBD',
    'mountpoint': 'Mount point',
    'cidr': 'Address (CIDR)',
    'cidr6': 'IPv6 address (CIDR)',
    'nofailback': 'Don’t move back',
    'dport': 'Destination port',
    'sport': 'Source port',
    'dest': 'Destination',
    'proto': 'Protocol',
    'iface': 'Interface',
    'autostart': 'Restart after a crash',
    'smtp': 'SMTP',
    'mailto': 'Send mail to',
    'mailfrom': 'Send mail from',
    'mailto-user': 'Send mail to users',
    'from-address': 'From',
    'ciuser': 'User',
    'cipassword': 'Password',
    'citype': 'Format',
    'cicustom': 'Own files',
    'ciupgrade': 'Upgrade packages',
    'sshkeys': 'SSH public keys',
    'ssh-public-keys': 'SSH public keys',
    'searchdomain': 'DNS domain',
    'nameserver': 'DNS servers',
    'ipconfig': 'IP address',
    'net': 'Network card',
    'scsi': 'SCSI disk',
    'sata': 'SATA disk',
    'ide': 'IDE disk',
    'virtio': 'VirtIO disk',
    'mp': 'Mount point',
    'rootfs': 'Root disk',
    'unused': 'Unused disk',
    'efidisk0': 'EFI disk',
    'tpmstate0': 'TPM state',
    'serial': 'Serial port',
    'parallel': 'Parallel port',
    'hostpci': 'PCI device',
    'dev': 'Device',
    'audio0': 'Audio device',
    'rng0': 'Random numbers',
    'vga': 'Display',
    'smbios1': 'SMBIOS',
    'tablet': 'Pointer as a tablet',
    'acpi': 'ACPI',
    'localtime': 'Clock in local time',
    'rtcbase': 'Clock',
    'startdate': 'Clock starts at',
    'freeze': 'Hold the CPU at start',
    'hotplug': 'Change while running',
    'vmgenid': 'Generation ID',
    'vmstatestorage': 'Storage for saved memory',
    'agent': 'Guest agent',
    'balloon': 'Least memory',
    'shares': 'Memory shares',
    'cpulimit': 'CPU limit',
    'cpuunits': 'CPU weight',
    'cmode': 'Console mode',
    'unprivileged': 'Unprivileged',
    'pve-userid': 'User',
    'comment': 'Comment',
    'notes': 'Notes',
    'delete': 'Settings to clear',
    'gw': 'Gateway',
    'desc': 'Description',
    'ugid': 'User or group',
    'ugid_type': 'Kind',
    'notafter': 'Valid until',
    'notbefore': 'Valid from',
    'san': 'Names',
    'pem': 'As text',
    'filename': 'File name',
    'store': 'Datastore',
    'remote-store': 'Datastore there',
    'remote-ns': 'Namespace there',
    'max-depth': 'Namespaces below',
    'auth-id': 'User or token',
    'ignore-verified': 'Skip what was verified',
    'outdated-after': 'Again after, in days',
    'remove-vanished': 'Remove what is gone at the source',
    'transfer-last': 'Only the newest of each',
    'label-text': 'Label',
    'media-set-name': 'Set',
    'media-set-ctime': 'Written',
    'media-set-uuid': 'Set ID',
    'uuid': 'UUID',
    'gc-schedule': 'Free space on this schedule',
    'prune-schedule': 'Prune on this schedule',
    'verify-new': 'Verify new backups',
    'notify-user': 'Who gets the mail',
    'snapname': 'Name',
    'snaptime': 'Taken',
    'dns1': 'DNS server 1',
    'dns2': 'DNS server 2',
    'dns3': 'DNS server 3',
    'search': 'Search domain',
    'serverid': 'Server ID',
    'productname': 'Product',
    'regdate': 'Registered',
    'nextduedate': 'Valid until',
    'level': 'Level',
    'gw6': 'IPv6 gateway',
    'hwaddr': 'MAC address',
    'ip6': 'IPv6 address',
    'mbps': 'MB per second',
    'mbps_rd': 'Read, MB per second',
    'mbps_wr': 'Written, MB per second',
    'aio': 'Asynchronous I/O',
    'ssd': 'Show it as an SSD',
    'ro': 'Read only',
    'iothread': 'Own I/O thread',
    'discard': 'Give freed space back',
    'amd-sev': 'AMD SEV',
    'intel-tdx': 'Intel TDX',
    'args': 'QEMU arguments',
    'smp': 'CPUs, old way',
    'tdf': 'Time drift fix',
    'hookscript': 'Hook script',
    'hugepages': 'Huge pages',
    'ivshmem': 'Shared memory between VMs',
    'spice_enhancements': 'SPICE extras',
    'vcpus': 'CPUs at the start',
    'allow-ksm': 'Share equal memory pages (KSM)',
    'affinity': 'CPU affinity',
    'lxc': 'Raw LXC settings',
    'tty': 'Terminals',
    'env': 'Environment variables',
    'entrypoint': 'Start command',
    'timezone': 'Time zone',
    'fstype': 'File system',
    'rng': 'Random numbers',
    'digest': 'Digest',
  };
}

/// A `key=value,key=value` text, read with the parts it can have. Keys that
/// [parts] doesn't know are kept as they are.
Map<String, String> parseProps(String text, List<FieldSpec> parts) {
  final out = <String, String>{};
  final byName = {for (final p in parts) p.name: p};
  final nameless = parts.where((p) => p.defaultKey).firstOrNull?.name;
  for (final piece in _splitQuoted(text)) {
    final i = piece.indexOf('=');
    if (i <= 0) {
      if (piece.trim().isNotEmpty) out[nameless ?? ''] = _unquote(piece.trim());
      continue;
    }
    final key = piece.substring(0, i).trim(), value = _unquote(piece.substring(i + 1));
    final spec = byName[key];
    // A nameless value that holds a "=" itself, like a base64 text.
    if (spec == null && nameless != null && out.isEmpty && !RegExp(r'^[A-Za-z][\w-]*$').hasMatch(key)) {
      out[nameless] = piece.trim();
      continue;
    }
    if (spec?.keyAlias != null) {
      // `virtio=AA:BB:…` says both the model and the address.
      out[spec!.keyAlias!] = key;
      out[spec.alias!] = value;
    } else {
      out[spec?.alias ?? key] = value;
    }
  }
  return out;
}

/// The text for [values], in the order of [parts] and with the nameless part
/// first.
String printProps(Map<String, String> values, List<FieldSpec> parts) {
  final order = <String>[
    for (final p in parts)
      if (p.defaultKey) p.name,
    for (final p in parts)
      if (!p.defaultKey && p.alias == null) p.name,
  ];
  final keys = [
    for (final k in order)
      if (values.containsKey(k)) k,
    for (final k in values.keys)
      if (!order.contains(k)) k,
  ];
  final nameless = parts.where((p) => p.defaultKey).firstOrNull?.name;
  return [
    for (final k in keys)
      if (values[k]!.isNotEmpty)
        (k == nameless || k.isEmpty) && k == keys.first ? _quote(values[k]!) : '$k=${_quote(values[k]!)}',
  ].join(',');
}

String _quote(String v) =>
    v.contains(',') || v.contains('"') ? '"${v.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"' : v;

String _unquote(String v) {
  final t = v.trim();
  if (t.length < 2 || !t.startsWith('"') || !t.endsWith('"')) return t;
  return t.substring(1, t.length - 1).replaceAllMapped(RegExp(r'\\(.)'), (m) => m[1]!);
}

Iterable<String> _splitQuoted(String text) sync* {
  final b = StringBuffer();
  var quoted = false, escaped = false;
  for (final c in text.split('')) {
    if (escaped) {
      escaped = false;
    } else if (quoted && c == r'\') {
      escaped = true;
    } else if (c == '"') {
      quoted = !quoted;
    } else if (c == ',' && !quoted) {
      yield b.toString();
      b.clear();
      continue;
    }
    b.write(c);
  }
  if (b.isNotEmpty) yield b.toString();
}
