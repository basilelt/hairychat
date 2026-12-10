import 'package:fluffychat/utils/macos_desktop.dart';
import 'package:material_ui/material_ui.dart';

class MacosDesktopSettings extends StatefulWidget {
  const MacosDesktopSettings({super.key});

  @override
  State<MacosDesktopSettings> createState() => _MacosDesktopSettingsState();
}

class _MacosDesktopSettingsState extends State<MacosDesktopSettings> {
  bool _keepRunning = MacosDesktop.keepRunning;
  bool _launchAtLogin = false;

  @override
  void initState() {
    super.initState();
    MacosDesktop.launchAtLogin.then((v) {
      if (mounted) setState(() => _launchAtLogin = v);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        SwitchListTile.adaptive(
          secondary: const Icon(Icons.notifications_active_outlined),
          title: const Text('Keep running when the window is closed'),
          subtitle: const Text(
            'Messages keep syncing and notifications keep arriving. Quit from the menu bar to stop.',
          ),
          value: _keepRunning,
          onChanged: (value) {
            setState(() => _keepRunning = value);
            MacosDesktop.setKeepRunning(value);
          },
        ),
        SwitchListTile.adaptive(
          secondary: const Icon(Icons.login_outlined),
          title: const Text('Launch at login'),
          value: _launchAtLogin,
          onChanged: (value) async {
            setState(() => _launchAtLogin = value);
            final actual = await MacosDesktop.setLaunchAtLogin(value);
            if (mounted) setState(() => _launchAtLogin = actual);
          },
        ),
        const Divider(),
      ],
    );
  }
}
