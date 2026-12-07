class FilePermissions {
  static int parse(String text) {
    if (!RegExp(r'^[0-7]{3,4}$').hasMatch(text.trim())) {
      throw const FormatException('请输入 3–4 位八进制权限，例如 644、755 或 0755');
    }
    return int.parse(text.trim(), radix: 8);
  }

  static int? fromSymbolic(String? permission) {
    if (permission == null || permission.length < 10) return null;
    final bits = permission.substring(1, 10);
    if (!RegExp(
      r'^[r-][w-][xsS-][r-][w-][xsS-][r-][w-][xtT-]$',
    ).hasMatch(bits)) {
      return null;
    }
    var value = 0;
    for (var i = 0; i < 9; i++) {
      if ('rwxst'.contains(bits[i])) value |= 1 << (8 - i);
    }
    if ('sS'.contains(bits[2])) value |= 0x800;
    if ('sS'.contains(bits[5])) value |= 0x400;
    if ('tT'.contains(bits[8])) value |= 0x200;
    return value;
  }

  static String octal(int mode) => mode.toRadixString(8).padLeft(4, '0');
  static String symbolic(int mode) {
    final bits = List.generate(
      9,
      (i) => mode & (1 << (8 - i)) != 0 ? 'rwx'[i % 3] : '-',
    );
    for (var i = 0; i < 3; i++) {
      final index = 2 + i * 3;
      if (mode & (0x800 >> i) != 0) {
        bits[index] = i == 2
            ? (bits[index] == 'x' ? 't' : 'T')
            : (bits[index] == 'x' ? 's' : 'S');
      }
    }
    return bits.join();
  }
}
