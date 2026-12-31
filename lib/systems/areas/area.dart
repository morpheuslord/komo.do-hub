import 'package:flutter/material.dart';

import '../../core/util/json.dart';
import '../../ui/widgets/status.dart';
import '../forms/form_model.dart';
import '../state/system_api.dart';
import 'area_screens.dart';

/// Something a menu of a connection leads to.
abstract class Entry {
  const Entry();

  String get title;
  IconData get icon;
  String? get subtitle => null;

  /// Whether this server and this account have it.
  bool offered(SystemAccess access, Place place);

  Widget page(String system, Place place);
}

/// A page of its own.
class PageEntry extends Entry {
  const PageEntry(this.title, this.icon, this.builder, {this.reads, this.subtitle, this.when});

  @override
  final String title;
  @override
  final IconData icon;
  @override
  final String? subtitle;

  /// The path it reads, which decides whether it is offered.
  final String? reads;
  final bool Function(SystemAccess access, Place place)? when;
  final Widget Function(String system, Place place) builder;

  @override
  bool offered(SystemAccess access, Place place) =>
      (reads == null || access.can('GET', reads!, place)) && (when?.call(access, place) ?? true);

  @override
  Widget page(String system, Place place) => builder(system, place);
}

/// A step on one thing of an [Area], or on the whole of it.
class AreaStep {
  const AreaStep(
    this.label,
    this.icon,
    this.verb,
    this.path, {
    this.confirm,
    this.confirmFor,
    this.destructive = false,
    this.typed = false,
    this.plan,
    this.values,
    this.preset,
    this.when,
    this.done,
    this.submit,
    this.answer,
    this.primary = false,
    this.page,
  });

  /// Opens a page instead of making a call.
  const AreaStep.open(this.label, this.icon, this.page, {this.when, this.primary = false})
    : verb = '',
      path = '',
      confirm = null,
      confirmFor = null,
      destructive = false,
      typed = false,
      plan = null,
      values = null,
      preset = null,
      done = null,
      submit = null,
      answer = null;

  final String label;
  final IconData icon;
  final String verb;
  final String path;

  /// What happens, asked before it is done.
  final String Function(J item)? confirm;

  /// The same where it depends on what was filled in. Null asks nothing.
  final String? Function(Map<String, Object?> values)? confirmFor;
  final bool destructive;

  /// The person types the name of the thing first.
  final bool typed;

  /// Asks for settings with a form.
  final FormPlan? plan;
  final Map<String, Object?> Function(J item)? values;
  final Map<String, Object?> Function(J item)? preset;
  final bool Function(J item)? when;
  final String? done;
  final String? submit;

  /// Something in the answer to show, like a new secret.
  final String? Function(Object? answer)? answer;
  final bool primary;
  final Widget Function(String system, Place place, J item)? page;
}

/// One kind of thing a system manages, like backup jobs or users: where they
/// are listed, how one reads, and what can be done with it.
///
/// What a server's version doesn't have or the account may not do isn't
/// offered. The forms come from the API's own description, so an [Area] only
/// says what deserves better words or a better order.
class Area extends Entry {
  const Area(
    this.title,
    this.icon,
    this.path, {
    this.subtitle,
    this.item,
    this.idKey,
    this.idOf,
    this.name,
    this.line,
    this.state,
    this.create,
    this.edit,
    this.createPath,
    this.createLabel,
    this.createTitle,
    this.preset = const {},
    this.types = const {},
    this.typeOf,
    this.kindKey,
    this.pathOfType,
    this.steps = const [],
    this.tools = const [],
    this.children = const [],
    this.single = false,
    this.reads = true,
    this.query = const {},
    this.keep,
    this.empty,
    this.deletes = true,
    this.deleteText,
    this.deletePlan,
    this.typedDelete = false,
    this.hidden = const {},
    this.shown = const {},
    this.when,
    this.note,
    this.edits = true,
    this.created,
    this.order,
    this.listOf,
    this.open,
    this.leading,
    this.editInitial,
    this.prepare,
    this.placeOf,
    this.whole = false,
  });

  @override
  final String title;
  @override
  final IconData icon;

  /// Where they are listed, or for a [single] one where its settings are.
  final String path;
  @override
  final String? subtitle;

  /// The path of one of them. Without it, the path of the list with one
  /// more variable, if the API has that.
  final String? item;

  /// Which value of a row fills the last variable of [item].
  final String? idKey;
  final String Function(J row)? idOf;

  final String Function(J row)? name;

  /// The line below the name.
  final String Function(J row)? line;
  final (String words, Tone tone)? Function(J row)? state;

  final FormPlan? create;
  final FormPlan? edit;
  final String? createPath;
  final String? createLabel;
  final String? createTitle;
  final Map<String, Object?> preset;

  /// The kinds one can add, by their value with their words. Asked first.
  final Map<String, String> types;
  final String? Function(J row)? typeOf;

  /// The setting a kind from [types] goes into, where it isn't `type`.
  final String? kindKey;

  /// Lists that have a path of their own for each kind: `{type}` in [path]
  /// and [item] is filled from the row.
  final String Function(String type)? pathOfType;

  final List<AreaStep> steps;

  /// Steps on the whole list, like applying pending changes.
  final List<AreaStep> tools;

  /// What belongs to one of them, like the rules of a group.
  final List<Entry> children;
  final bool single;

  /// One of them can be read by itself.
  final bool reads;
  final Map<String, Object?> query;

  /// Which rows of the list belong here.
  final bool Function(J row, Place place)? keep;
  final String? empty;
  final bool deletes;
  final String Function(J row)? deleteText;
  final FormPlan? deletePlan;
  final bool typedDelete;

  /// Values not worth showing.
  final Set<String> hidden;

  /// Better words for single values.
  final Map<String, String Function(Object? value, J row)> shown;
  final bool Function(SystemAccess access, Place place)? when;

  /// Said above the list.
  final String? note;
  final bool edits;

  /// Something in the answer to a new one to show, like a secret.
  final String? Function(Object? answer)? created;
  final int Function(J a, J b)? order;

  /// The rows, for an answer that isn't a plain list.
  final List<J> Function(Object? answer)? listOf;

  /// Opens something else than the usual page for a row.
  final Widget? Function(String system, Place place, J row)? open;
  final Widget Function(BuildContext context, J row)? leading;

  /// Changes the present values before the edit form shows them.
  final Map<String, Object?> Function(J row)? editInitial;
  final Map<String, Object?> Function(Map<String, Object?> values)? prepare;

  /// An edit sends every setting again, because the server drops the ones
  /// that are missing.
  final bool whole;

  /// Every variable a row fills, for paths that need more than one.
  final Place Function(J row)? placeOf;

  @override
  bool offered(SystemAccess access, Place place) =>
      access.can('GET', path, place) && (when?.call(access, place) ?? true);

  @override
  Widget page(String system, Place place) => single
      ? AreaSingleScreen(system: system, area: this, place: place)
      : AreaListScreen(system: system, area: this, place: place);

  /// The page of one of them, reached without its list.
  Widget itemPage(String system, Place place, J row) =>
      AreaItemScreen(system: system, area: this, place: place, row: row);

  /// The path of one of them in this version of the API, or null.
  String? itemPath(SystemAccess access) {
    if (item != null) return item;
    final schema = access.schema;
    if (schema == null) return null;
    for (final p in schema.paths) {
      if (!p.startsWith('$path/{') || !p.endsWith('}')) continue;
      if (!p.substring(path.length + 1).contains('/')) return p;
    }
    return null;
  }

  /// The last variable of [template], which names the thing.
  static String keyOf(String template) => RegExp(r'\{([\w-]+)\}[^{}]*$').firstMatch(template)?[1] ?? 'id';

  String idIn(J row, String key) {
    if (idOf != null) return idOf!(row);
    if (idKey != null) return row.str(idKey!);
    for (final k in [key, 'id', 'name']) {
      if (row.str(k).isNotEmpty) return row.str(k);
    }
    return '';
  }

  String nameIn(J row, String key) {
    final n = name?.call(row) ?? '';
    return n.isNotEmpty ? n : idIn(row, key);
  }
}
