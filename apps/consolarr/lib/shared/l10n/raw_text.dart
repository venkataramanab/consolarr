// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:flutter/widgets.dart';
import 'package:l10n/l10n.dart';

/// [raw] as it should be **displayed**: in a right-to-left layout it is
/// wrapped in a first-strong isolate (see `isolate` in `package:l10n`), so a
/// path, URL, host or version keeps its left-to-right order instead of
/// showing `/downloads/example` as "downloads/example/".
///
/// Display only. The clipboard, semantics values that are copied, data, logs
/// and analytics always get the raw string. In a left-to-right layout the
/// string is returned unchanged.
String displayRaw(BuildContext context, String raw) =>
    Directionality.of(context) == TextDirection.rtl ? isolate(raw) : raw;
