// SPDX-License-Identifier: GPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

/// An empty or error state that fills the rest of a scroll view, centered in
/// the part the user can see.
///
/// The floating bottom bar covers the last `padding.bottom` of every page, so
/// the state is padded by it (a plain `SliverFillRemaining` would centre text
/// in the whole viewport and let it scroll behind the bar). The padding sits
/// outside the state's own scroll view, so at a large text size that view
/// scrolls inside a viewport that ends above the bar. Do not add a trailing
/// bottom spacer after it.
Widget emptySliver({required EdgeInsets padding, required Widget child}) =>
    SliverFillRemaining(
      hasScrollBody: true,
      child: Padding(
        padding: EdgeInsets.only(bottom: padding.bottom),
        child: child,
      ),
    );
