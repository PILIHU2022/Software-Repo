/// 桌面宿主的路径与命令构造：纯函数测试，不启动真实桌面进程。
import 'dart:io';

import 'package:baidunetgo/core/core_host.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('joinDesktopPath', () {
    test('使用参数指定的分隔符', () {
      expect(
        joinDesktopPath(r'C:\Users\me', 'BaiduNetGo', separator: '\\'),
        r'C:\Users\me\BaiduNetGo',
      );
      expect(
        joinDesktopPath('/home/me', 'BaiduNetGo', separator: '/'),
        '/home/me/BaiduNetGo',
      );
    });

    test('默认分隔符取当前平台', () {
      expect(
        joinDesktopPath('base', 'leaf'),
        'base${Platform.pathSeparator}leaf',
      );
    });

    test('已有末尾分隔符或空段时保持原样', () {
      expect(joinDesktopPath('/home/me/', 'leaf'), '/home/me/leaf');
      expect(
        joinDesktopPath('C:\\Users\\me\\', 'leaf', separator: '\\'),
        r'C:\Users\me\leaf',
      );
      expect(joinDesktopPath('', 'leaf'), 'leaf');
      expect(joinDesktopPath('/home/me', ''), '/home/me');
      expect(joinDesktopPath('', ''), '');
    });
  });

  group('resolveDesktopDirs', () {
    test('Windows 沿用旧 MyGo 的 APPDATA 数据目录', () {
      final dirs = resolveDesktopDirs(
        operatingSystem: 'windows',
        environment: const {
          'APPDATA': r'C:\Users\me\AppData\Roaming',
          'LOCALAPPDATA': r'C:\Users\me\AppData\Local',
        },
      );
      expect(dirs.files, r'C:\Users\me\AppData\Roaming\BaiduNetGo');
      expect(dirs.cache, r'C:\Users\me\AppData\Local\BaiduNetGo\cache');
      expect(
        dirs.downloads,
        r'C:\Users\me\AppData\Roaming\BaiduNetGo\downloads',
      );
    });

    test('Windows 缺少 APPDATA 时回落到 USERPROFILE', () {
      final dirs = resolveDesktopDirs(
        operatingSystem: 'windows',
        environment: const {'USERPROFILE': r'C:\Users\me'},
      );
      expect(dirs.files, r'C:\Users\me\AppData\Roaming\BaiduNetGo');
      expect(dirs.cache, r'C:\Users\me\AppData\Roaming\BaiduNetGo\cache');
      expect(
        dirs.downloads,
        r'C:\Users\me\AppData\Roaming\BaiduNetGo\downloads',
      );
    });

    test('Windows 没有任何环境变量时落到 fallbackTemp', () {
      final dirs = resolveDesktopDirs(
        operatingSystem: 'windows',
        environment: const {},
        fallbackTemp: r'D:\Temp',
      );
      expect(dirs.files, r'D:\Temp\BaiduNetGo');
      expect(dirs.cache, r'D:\Temp\BaiduNetGo\cache');
      expect(dirs.downloads, r'D:\Temp\BaiduNetGo\downloads');
    });

    test('Windows 的 PROFILE 与 CACHE 覆盖优先', () {
      final dirs = resolveDesktopDirs(
        operatingSystem: 'windows',
        environment: const {
          'APPDATA': r'C:\Users\me\AppData\Roaming',
          'LOCALAPPDATA': r'C:\Users\me\AppData\Local',
          'BAIDUNETGO_PROFILE': r'D:\bng-profile',
          'BAIDUNETGO_CACHE': r'E:\bng-cache',
        },
      );
      expect(dirs.files, r'D:\bng-profile');
      expect(dirs.cache, r'E:\bng-cache');
      expect(dirs.downloads, r'D:\bng-profile\downloads');
    });

    test('Windows 只设置 PROFILE 时缓存也落在 profile 下', () {
      final dirs = resolveDesktopDirs(
        operatingSystem: 'windows',
        environment: const {
          'APPDATA': r'C:\Users\me\AppData\Roaming',
          'LOCALAPPDATA': r'C:\Users\me\AppData\Local',
          'BAIDUNETGO_PROFILE': r'D:\bng-profile',
        },
      );
      expect(dirs.files, r'D:\bng-profile');
      expect(dirs.cache, r'D:\bng-profile\cache');
      expect(dirs.downloads, r'D:\bng-profile\downloads');
    });

    test('Linux 使用 XDG 目录并支持覆盖', () {
      final defaults = resolveDesktopDirs(
        operatingSystem: 'linux',
        environment: const {'HOME': '/home/me'},
      );
      expect(defaults.files, '/home/me/.config/BaiduNetGo');
      expect(defaults.cache, '/home/me/.config/BaiduNetGo/cache');
      expect(defaults.downloads, '/home/me/.config/BaiduNetGo/downloads');

      final xdg = resolveDesktopDirs(
        operatingSystem: 'linux',
        environment: const {
          'HOME': '/home/me',
          'XDG_CONFIG_HOME': '/home/me/.cfg',
        },
      );
      expect(xdg.files, '/home/me/.cfg/BaiduNetGo');
      expect(xdg.cache, '/home/me/.cfg/BaiduNetGo/cache');
      expect(xdg.downloads, '/home/me/.cfg/BaiduNetGo/downloads');

      final overridden = resolveDesktopDirs(
        operatingSystem: 'linux',
        environment: const {
          'HOME': '/home/me',
          'BAIDUNETGO_PROFILE': '/data/bng',
          'BAIDUNETGO_CACHE': '/tmp/bng-cache',
        },
      );
      expect(overridden.files, '/data/bng');
      expect(overridden.cache, '/tmp/bng-cache');
      expect(overridden.downloads, '/data/bng/downloads');
    });

    test('macOS 使用 Library 目录并支持覆盖与 fallback', () {
      final defaults = resolveDesktopDirs(
        operatingSystem: 'macos',
        environment: const {'HOME': '/Users/me'},
      );
      expect(
        defaults.files,
        '/Users/me/Library/Application Support/BaiduNetGo',
      );
      expect(defaults.cache, '/Users/me/Library/Caches/BaiduNetGo');
      expect(
        defaults.downloads,
        '/Users/me/Library/Application Support/BaiduNetGo/downloads',
      );

      final overridden = resolveDesktopDirs(
        operatingSystem: 'macos',
        environment: const {
          'HOME': '/Users/me',
          'BAIDUNETGO_PROFILE': '/data/bng',
          'BAIDUNETGO_CACHE': '/tmp/bng-cache',
        },
      );
      expect(overridden.files, '/data/bng');
      expect(overridden.cache, '/tmp/bng-cache');
      expect(overridden.downloads, '/data/bng/downloads');

      final profileOnly = resolveDesktopDirs(
        operatingSystem: 'macos',
        environment: const {
          'HOME': '/Users/me',
          'BAIDUNETGO_PROFILE': '/data/bng',
        },
      );
      expect(profileOnly.files, '/data/bng');
      expect(profileOnly.cache, '/data/bng/cache');
      expect(profileOnly.downloads, '/data/bng/downloads');

      final fallback = resolveDesktopDirs(
        operatingSystem: 'macos',
        environment: const {},
        fallbackTemp: '/tmp/fallback',
      );
      expect(fallback.files, '/tmp/fallback/BaiduNetGo');
      expect(fallback.cache, '/tmp/fallback/BaiduNetGo/cache');
      expect(fallback.downloads, '/tmp/fallback/BaiduNetGo/downloads');
    });
  });

  group('coreLibraryCandidates', () {
    test('Windows 依次查找 BNG_CORE_LIB、exe 同级、lib 与 build', () {
      final candidates = coreLibraryCandidates(
        operatingSystem: 'windows',
        executablePath: r'C:\Apps\BaiduNetGo\baidunetgo.exe',
        environment: const {'BNG_CORE_LIB': r'D:\custom\bngcore.dll'},
        currentDirectory: r'C:\dev\bng',
      );
      expect(candidates, const [
        r'D:\custom\bngcore.dll',
        r'C:\Apps\BaiduNetGo\bngcore.dll',
        r'C:\Apps\BaiduNetGo\lib\bngcore.dll',
        r'C:\Apps\BaiduNetGo\libbngcore.dll',
        r'C:\Apps\BaiduNetGo\lib\libbngcore.dll',
        r'C:\Apps\BaiduNetGo\..\bngcore.dll',
        r'C:\dev\bng\bngcore.dll',
        r'C:\dev\bng\build\bngcore.dll',
        r'C:\dev\bng\build\windows\bngcore.dll',
      ]);
    });

    test('Windows 不设置工作目录时只查 exe 周边', () {
      final candidates = coreLibraryCandidates(
        operatingSystem: 'windows',
        executablePath: r'C:\Apps\baidunetgo.exe',
        environment: const {},
      );
      expect(candidates, const [
        r'C:\Apps\bngcore.dll',
        r'C:\Apps\lib\bngcore.dll',
        r'C:\Apps\libbngcore.dll',
        r'C:\Apps\lib\libbngcore.dll',
        r'C:\Apps\..\bngcore.dll',
      ]);
    });

    test('Linux 与 macOS 按平台核心文件名查找', () {
      final linux = coreLibraryCandidates(
        operatingSystem: 'linux',
        executablePath: '/opt/baidunetgo/baidunetgo',
        environment: const {'BNG_CORE_LIB': '/custom/libbngcore.so'},
      );
      expect(linux, const [
        '/custom/libbngcore.so',
        '/opt/baidunetgo/lib/libbngcore.so',
        '/opt/baidunetgo/libbngcore.so',
        '/opt/baidunetgo/../libbngcore.so',
      ]);

      final macos = coreLibraryCandidates(
        operatingSystem: 'macos',
        executablePath:
            '/Applications/BaiduNetGo.app/Contents/MacOS/baidunetgo',
        environment: const {},
      );
      expect(macos, const [
        '/Applications/BaiduNetGo.app/Contents/MacOS/lib/libbngcore.dylib',
        '/Applications/BaiduNetGo.app/Contents/MacOS/libbngcore.dylib',
        '/Applications/BaiduNetGo.app/Contents/MacOS/../libbngcore.dylib',
      ]);
    });
  });

  group('desktopOpenCommand', () {
    test('Windows 文件走 FileProtocolHandler，文件夹交给 explorer', () {
      expect(
        desktopOpenCommand(
          target: r'C:\Users\me\a.txt',
          operatingSystem: 'windows',
        ),
        const DesktopCommand('rundll32.exe', [
          'url.dll,FileProtocolHandler',
          r'C:\Users\me\a.txt',
        ]),
      );
      expect(
        desktopOpenCommand(
          target: r'C:\Users\me\folder',
          operatingSystem: 'windows',
          isDirectory: true,
        ),
        const DesktopCommand('explorer.exe', [r'C:\Users\me\folder']),
      );
    });

    test('Linux 与 macOS 交给 xdg-open / open', () {
      expect(
        desktopOpenCommand(
          target: '/home/me/a.txt',
          operatingSystem: 'linux',
        ),
        const DesktopCommand('xdg-open', ['/home/me/a.txt']),
      );
      expect(
        desktopOpenCommand(
          target: 'https://example.com/a',
          operatingSystem: 'macos',
        ),
        const DesktopCommand('open', ['https://example.com/a']),
      );
    });
  });

  group('desktopRevealCommand', () {
    test('按平台在文件管理器中定位文件', () {
      expect(
        desktopRevealCommand(
          path: r'C:\Users\me\a.txt',
          operatingSystem: 'windows',
        ),
        const DesktopCommand('explorer.exe', [r'/select,C:\Users\me\a.txt']),
      );
      expect(
        desktopRevealCommand(
          path: '/Users/me/a.txt',
          operatingSystem: 'macos',
        ),
        const DesktopCommand('open', ['-R', '/Users/me/a.txt']),
      );
      expect(
        desktopRevealCommand(
          path: '/home/me/a.txt',
          operatingSystem: 'linux',
        ),
        const DesktopCommand('xdg-open', ['/home/me']),
      );
    });
  });

  group('mpvArguments', () {
    test('有标题时添加 force-media-title，否则只有地址', () {
      expect(
        mpvArguments(url: 'http://127.0.0.1:8080/video.mp4'),
        const ['http://127.0.0.1:8080/video.mp4'],
      );
      expect(
        mpvArguments(
          url: 'http://127.0.0.1:8080/video.mp4',
          title: '电影.mkv',
        ),
        const [
          '--force-media-title=电影.mkv',
          'http://127.0.0.1:8080/video.mp4',
        ],
      );
      expect(
        mpvArguments(url: 'http://127.0.0.1:8080/video.mp4', title: ''),
        const ['http://127.0.0.1:8080/video.mp4'],
      );
    });
  });

  group('DesktopCommand', () {
    test('按可执行文件与参数列表比较', () {
      const a = DesktopCommand('xdg-open', ['/tmp/a', '/tmp/b']);
      const same = DesktopCommand('xdg-open', ['/tmp/a', '/tmp/b']);
      const otherArgs = DesktopCommand('xdg-open', ['/tmp/a']);
      const otherExe = DesktopCommand('open', ['/tmp/a', '/tmp/b']);
      expect(a, same);
      expect(a.hashCode, same.hashCode);
      expect(a, isNot(otherArgs));
      expect(a, isNot(otherExe));
    });
  });
}
