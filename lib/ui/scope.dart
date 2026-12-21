import 'package:flutter/widgets.dart';

import '../core/store.dart';

/// Accès à l'état global depuis n'importe quel widget.
///
/// [active] à false (page gardée en mémoire mais cachée) : ses widgets ne sont plus reconstruits à chaque
/// changement d'état ; ils rattrapent leur retard, une seule fois, quand la page revient à l'écran.
class AppScope extends StatefulWidget {
  final AppState state;
  final bool active;
  final Widget child;
  const AppScope({super.key, required this.state, this.active = true, required this.child});

  static AppState of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<_Scope>()!.state;
  static AppState read(BuildContext c) => c.getInheritedWidgetOfExactType<_Scope>()!.state;

  @override
  State<AppScope> createState() => _AppScopeState();
}

class _AppScopeState extends State<AppScope> {
  int _version = 0;
  bool _late = false;

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_changed);
  }

  @override
  void didUpdateWidget(AppScope old) {
    super.didUpdateWidget(old);
    if (!identical(old.state, widget.state)) {
      old.state.removeListener(_changed);
      widget.state.addListener(_changed);
    }
    if (widget.active && _late) {
      _late = false;
      _version++;
    }
  }

  @override
  void dispose() {
    widget.state.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (widget.active) {
      setState(() => _version++);
    } else {
      _late = true;
    }
  }

  @override
  Widget build(BuildContext context) => _Scope(state: widget.state, version: _version, child: widget.child);
}

class _Scope extends InheritedWidget {
  final AppState state;
  final int version;
  const _Scope({required this.state, required this.version, required super.child});
  @override
  bool updateShouldNotify(_Scope old) => !identical(old.state, state) || old.version != version;
}
