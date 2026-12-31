import 'core/system_type.dart';
import 'pbs/pbs_type.dart';
import 'pdm/pdm_type.dart';
import 'pve/pve_type.dart';

/// Every kind of system the app knows beside Komodo, in the order they are
/// offered. A new kind is added here and nowhere else.
const systemTypes = <SystemType>[PveType(), PbsType(), PdmType()];

SystemType? systemType(String id) => systemTypes.where((t) => t.id == id).firstOrNull;
