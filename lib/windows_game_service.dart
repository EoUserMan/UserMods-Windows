import 'dart:io';

class WindowsGameInstallation {
  final Directory directory;
  final File executable;
  const WindowsGameInstallation(this.directory, this.executable);
}

class WindowsGameService {
  static Future<WindowsGameInstallation?> findAmongUs() async {
    final env = Platform.environment;
    final candidates = <String>[
      if (env['ProgramFiles(x86)'] != null)
        '${env['ProgramFiles(x86)']}\\Steam\\steamapps\\common\\Among Us',
      if (env['ProgramFiles'] != null)
        '${env['ProgramFiles']}\\Steam\\steamapps\\common\\Among Us',
      if (env['LOCALAPPDATA'] != null)
        '${env['LOCALAPPDATA']}\\Programs\\Among Us',
      if (env['USERPROFILE'] != null)
        '${env['USERPROFILE']}\\Games\\Among Us',
      '${Directory.current.path}\\Among Us',
      Directory.current.path,
    ];
    for (final path in candidates.toSet()) {
      final dir = Directory(path);
      final exe = File('${dir.path}\\Among Us.exe');
      if (await exe.exists()) return WindowsGameInstallation(dir, exe);
    }
    return null;
  }
}