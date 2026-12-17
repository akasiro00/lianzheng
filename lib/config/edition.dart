/// 编译期版本标识与权限守卫。
///
/// 构建管理版（默认）：
///   flutter build windows --dart-define=EDITION=admin
///   flutter build apk --dart-define=EDITION=admin
///
/// 构建用户版（只读查看，编译期裁剪编辑与规则修改能力）：
///   flutter build windows --dart-define=EDITION=user
///   flutter build apk --dart-define=EDITION=user
const String kAppEdition = String.fromEnvironment(
  'EDITION',
  defaultValue: 'admin',
);

/// 是否为开发/管理版。常量判断可被 Dart AOT 编译器进行死代码消除。
const bool kIsAdminEdition = kAppEdition != 'user';

/// 是否为交付用户的只读查看版。
const bool kIsUserEdition = kAppEdition == 'user';

/// 单位端是否允许编辑人员详表内容。
const bool kCanEditUnitArchive = kIsAdminEdition;

/// 是否允许修改必填项规则及导出配置包。
const bool kCanConfigureRequiredRules = kIsAdminEdition;

/// 是否允许维护组织机构树（新建、编辑、排序、调级、删除及导出机构包）。
const bool kCanManageOrganization = kIsAdminEdition;

/// 是否允许查看与追查亲属星图（用户版隐藏星图功能）。
const bool kCanViewKinshipStar = kIsAdminEdition;

/// 版本展示文案。
const String kEditionLabel = kIsAdminEdition ? '管理版' : '用户版';
