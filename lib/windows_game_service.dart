import 'dart:io';

class WindowsGameInstallation {
  final Directory directory;
  final File executable;
  const WindowsGameInstallation(this.directory, this.executable);
}

class WindowsGameService {
  static Future<WindowsGameInstallation?> findAmongUs() async {
    final env = Platform.environment;
    final programFilesX86 = env['ProgramFiles(x86)'];
    final programFiles = env['ProgramFiles'];
    final localAppData = env['LOCALAPPDATA'];
    final userProfile = env['USERPROFILE'];
    final candidates = <String>[
      if (programFilesX86 != null) '$programFilesX86\\Steam\\steamapps\\common\\Among Us',
      if (programFiles != null) '$programFiles\\Steam\\steamapps\\common\\Among Us',
      if (localAppData != null) '$localAppData\\Programs\\Among Us',
      if (userProfile != null) '$userProfile\\Games\\Among Us',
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