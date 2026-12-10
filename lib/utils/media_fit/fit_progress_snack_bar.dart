// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

void showFitProgressSnackBar(
  ScaffoldMessengerState messenger, {
  required String title,
  required ValueListenable<double?> progress,
  required String cancelLabel,
  required VoidCallback onCancel,
}) {
  messenger.clearSnackBars();
  messenger.showSnackBar(
    SnackBar(
      key: const ValueKey('fit_progress_snack_bar'),
      showCloseIcon: false,
      persist: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Text(title, overflow: TextOverflow.ellipsis, maxLines: 1),
          ValueListenableBuilder<double?>(
            valueListenable: progress,
            builder: (context, value, _) => LinearProgressIndicator(
              value: value,
              color: Theme.of(context).colorScheme.onInverseSurface,
            ),
          ),
        ],
      ),
      action: SnackBarAction(label: cancelLabel, onPressed: onCancel),
    ),
  );
}
