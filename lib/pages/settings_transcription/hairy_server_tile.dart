import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/date_time_extension.dart';
import 'package:fluffychat/utils/transcription/transcription_service.dart';
import 'package:material_ui/material_ui.dart';

/// Tells the user whether their HairyChat server is doing the work, or this
/// device is because the server is offline.
class HairyServerTile extends StatelessWidget {
  const HairyServerTile({
    super.key,
    required this.description,
    required this.status,
    this.aliveAt,
  });

  final String description;
  final ServerStatus status;
  final DateTime? aliveAt;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final online = status == ServerStatus.online;
    final aliveAt = this.aliveAt;
    return ListTile(
      key: const Key('hairy_server_status'),
      leading: Icon(
        online ? Icons.dns : Icons.cloud_off_outlined,
        color: online ? theme.colorScheme.primary : theme.colorScheme.error,
      ),
      title: Text(description),
      subtitle: Text(
        online
            ? l10n.hairyServerOnline
            : aliveAt == null
            ? l10n.hairyServerNeverSeen
            : l10n.hairyServerOffline(aliveAt.localizedTime(context)),
        style: TextStyle(color: online ? null : theme.colorScheme.error),
      ),
    );
  }
}
