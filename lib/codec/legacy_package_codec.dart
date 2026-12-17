// 1.1.0 数据包（.zip）与组织机构包（当前部门.zip）编解码器。
// 严格兼容原 `archive.py`：固定密钥 `abcdefgabcdefg12` 的 AES-128-ECB + PKCS7 + 双层 Base64。

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart';

import '../domain/models.dart';
import '../domain/organization.dart';
import '../domain/progress.dart';

/// 固定密钥仅用于兼容 1.1.0 旧版文件格式，不构成存储安全边界。
final Uint8List kLegacyPackageKey = Uint8List.fromList(
  utf8.encode('abcdefgabcdefg12'),
);

/// 数据包大小上限（32 MB），防止恶意大包耗尽内存。
const int kMaxLegacyPackageBytes = 32 * 1024 * 1024;

/// 递归规范化 JSON 对象（Map 按 Key 字典序排序），用于稳定的 SHA-256 摘要计算。
dynamic canonicalizeJsonValue(dynamic value) {
  if (value is Map) {
    final keys = value.keys.map((k) => k.toString()).toList()..sort();
    return <String, dynamic>{
      for (final k in keys) k: canonicalizeJsonValue(value[k]),
    };
  }
  if (value is List) {
    return value.map(canonicalizeJsonValue).toList();
  }
  return value;
}

/// 生成规范化 JSON 文本（键排序，中文不转义）。
String canonicalJsonEncode(dynamic value) {
  return jsonEncode(canonicalizeJsonValue(value));
}

/// 计算单条详表记录的 SHA-256 摘要（十六进制小写）。
String computeRecordDigest(Map<String, dynamic> record) {
  final canonical = canonicalJsonEncode(record);
  return sha256.convert(utf8.encode(canonical)).toString();
}

/// 编码为 1.1.0 格式数据包字节（Base64(AES-128-ECB-PKCS7(Base64(UTF8(JSON))))）。
Uint8List encodeLegacyPackage(dynamic value) {
  final innerBase64 = base64Encode(utf8.encode(jsonEncode(value)));
  final plaintext = Uint8List.fromList(utf8.encode(innerBase64));

  final cipher = PaddedBlockCipherImpl(
    PKCS7Padding(),
    ECBBlockCipher(AESEngine()),
  )..init(
    true,
    PaddedBlockCipherParameters<CipherParameters, CipherParameters>(
      KeyParameter(kLegacyPackageKey),
      null,
    ),
  );

  final ciphertext = cipher.process(plaintext);
  return Uint8List.fromList(ascii.encode('${base64Encode(ciphertext)}\r\n'));
}

/// 解码 1.1.0 格式数据包字节。
dynamic decodeLegacyPackage(Uint8List rawBytes) {
  if (rawBytes.length > kMaxLegacyPackageBytes) {
    throw const FormatException('数据包超过 32 MB');
  }
  try {
    // 清除 CR/LF 换行符后再 Base64 解码
    final cleaned = StringBuffer();
    for (final byte in rawBytes) {
      if (byte == 0x0A || byte == 0x0D) continue;
      if (byte > 0x7F) {
        throw const FormatException('非法 Base64 字符');
      }
      cleaned.writeCharCode(byte);
    }
    final ciphertext = base64Decode(cleaned.toString());
    if (ciphertext.isEmpty || ciphertext.length % 16 != 0) {
      throw const FormatException('密文长度不是 AES 块大小的整数倍');
    }

    final cipher = PaddedBlockCipherImpl(
      PKCS7Padding(),
      ECBBlockCipher(AESEngine()),
    )..init(
      false,
      PaddedBlockCipherParameters<CipherParameters, CipherParameters>(
        KeyParameter(kLegacyPackageKey),
        null,
      ),
    );

    final innerBytes = cipher.process(ciphertext);
    final innerText = ascii.decode(innerBytes).replaceAll(RegExp(r'[\r\n]'), '');
    final jsonBytes = base64Decode(innerText);
    return jsonDecode(utf8.decode(jsonBytes));
  } catch (error) {
    if (error is FormatException && error.message == '数据包超过 32 MB') {
      rethrow;
    }
    throw const FormatException('无法解析 1.1.0 数据包，文件可能损坏或格式不同');
  }
}

/// 提取档案包中的记录数组（要求至少包含 1 条记录）。
List<Map<String, dynamic>> extractLegacyPackageRecords(dynamic decoded) {
  if (decoded is! List || decoded.isEmpty) {
    throw const FormatException('档案包应包含至少一条档案');
  }
  return decoded.map((item) {
    if (item is! Map) {
      throw const FormatException('档案包内存在非对象格式的记录');
    }
    return Map<String, dynamic>.from(item);
  }).toList();
}

/// 编码《当前部门.zip》组织机构包（兼容 1.1.0 格式，先校验无重复编码）。
Uint8List encodeOrganizationPackage(OrgNode root) {
  OrganizationIndex(root);
  return encodeLegacyPackage({'root': root.toJson()});
}

/// 解析《当前部门.zip》组织机构包并校验无重复机构编码。
OrgNode decodeOrganizationPackage(Uint8List rawBytes) {
  final decoded = decodeLegacyPackage(rawBytes);
  dynamic rawRoot = decoded is Map ? decoded['root'] : null;
  if (rawRoot is String) {
    rawRoot = jsonDecode(rawRoot);
  }
  if (rawRoot is! Map || rawRoot['children'] is! List) {
    throw const FormatException('数据包缺少组织机构树');
  }
  final root = OrgNode.fromJson(Map<String, dynamic>.from(rawRoot));
  // 构建索引以校验是否存在重复机构编码
  OrganizationIndex(root);
  return root;
}

/// 内网 1.1.0 单机版标准档案包的全部 48 个章节数组键名（对齐内网原版导出包）。
const List<String> kIntranetSectionKeys = [
  'AboardDeposit',
  'AuditSituation',
  'CarUse',
  'ChildrenMarriage',
  'DishonestBehavior',
  'ExplainToTtheOrganization',
  'FamilyAboardWork',
  'FamilyAbroad',
  'FamilyAttendSchool',
  'FamilyCar',
  'FamilyHouse',
  'FamilyImmigrant',
  'FamilyInfo',
  'FamilyInvest',
  'FamilyRegEnterprise',
  'FamilyStyleAndTutoring',
  'FamilyTrackDuty',
  'FamilyWork',
  'FirstDeal',
  'IllegalUseOfOfficialVehicles',
  'IndependentRewards',
  'InterventionCases',
  'LaborIncome',
  'LeaderReportOnWorkAndMorality',
  'LitigationSituation',
  'MarriageInfo',
  'OnePostWithTwoResponsibilities',
  'PayInfo',
  'PersonBanquet',
  'PersonFinancing',
  'PersonFund',
  'PersonInsurance',
  'PersonParttime',
  'PersonPassport',
  'PersonShares',
  'PoliticalTalks',
  'PublicOpinionReflection',
  'PublicSecurityPunishment',
  'ReportingCommitments',
  'ResearchFunds',
  'ResumeInfo',
  'RunABusiness',
  'VoluntarilyHandInBribes',
  'YearCheckInfo',
  'familyEquityInvestmentEntity',
  'familyEquityInvestmentFundEntity',
  'familyLegalServicesEntity',
  'notFamilyHoseEntity',
];

/// 内网 1.1.0 标准 `PersonInfo` 的全部 67 个标准字段名。
const List<String> kIntranetPersonInfoKeys = [
  'address',
  'archived',
  'birth',
  'birthplace',
  'branchCode1',
  'branchCode2',
  'branchCode3',
  'branchCode4',
  'branchCode5',
  'branchCode6',
  'branchCode7',
  'branchCode8',
  'cadreType',
  'cadreTypeCode',
  'cantonalCont',
  'ccpRepresentative',
  'createTime',
  'creatorId',
  'deleteStatus',
  'diccm',
  'employUserId',
  'employUserName',
  'firstHandType',
  'health',
  'id',
  'idCard',
  'idCardType',
  'identityImported',
  'isInspectionCadre',
  'isIntact',
  'isSecretNetworks',
  'isTeam',
  'job',
  'jobEducation',
  'joinPartyTime',
  'joinWorkTime',
  'lzBranchName',
  'lzInnerCode',
  'mobilePhone',
  'name',
  'nation',
  'newestFlag',
  'npc',
  'onlyOneFlag',
  'orderNum',
  'origin',
  'originAddress',
  'parentBranchName',
  'parentInnerCode',
  'pccm',
  'personInnerCode',
  'politicalAdvisors',
  'politicalVisage',
  'rank',
  'rankPosition',
  'registerTime',
  'secondRank',
  'secondSupervise',
  'sex',
  'sortOrder',
  'timeEducation',
  'timeEducationSchool',
  'updateTime',
  'updatorId',
  'useFlag',
  'workUnit',
  'yearTime',
];

const String _kBase62Alphabet =
    '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';

String _generateIntranetShortId() {
  final rng = Random.secure();
  return List.generate(
    22,
    (_) => _kBase62Alphabet[rng.nextInt(_kBase62Alphabet.length)],
  ).join();
}

String _formatIntranetDateTime(DateTime dt) {
  final y = dt.year.toString().padLeft(4, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  final ss = dt.second.toString().padLeft(2, '0');
  final ms = dt.millisecond.toString().padLeft(3, '0');
  return '$y-$m-${d}T$hh:$mm:$ss.$ms';
}

String _mapEnumValue(String raw, Map<String, String> mapping) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  return mapping[trimmed] ?? trimmed;
}

const Map<String, String> _kSexToCode = {
  '男': '1',
  '女': '2',
};

const Map<String, String> _kIdCardTypeToCode = {
  '居民身份证': 'id_card_type_1519',
  '身份证': 'id_card_type_1519',
  '其他': 'id_card_type_1520',
};

const Map<String, String> _kNationToCode = {
  '汉族': 'mz_258',
  '汉': 'mz_258',
  '蒙古族': 'mz_259',
  '回族': 'mz_260',
  '藏族': 'mz_261',
  '维吾尔族': 'mz_262',
  '苗族': 'mz_263',
  '彝族': 'mz_264',
  '壮族': 'mz_265',
  '布依族': 'mz_266',
  '朝鲜族': 'mz_267',
  '满族': 'mz_268',
  '侗族': 'mz_269',
  '瑶族': 'mz_270',
  '白族': 'mz_271',
  '土家族': 'mz_272',
  '哈尼族': 'mz_273',
  '哈萨克族': 'mz_274',
  '傣族': 'mz_275',
  '黎族': 'mz_276',
  '傈僳族': 'mz_277',
  '佤族': 'mz_278',
  '畲族': 'mz_279',
  '高山族': 'mz_280',
  '拉祜族': 'mz_281',
  '水族': 'mz_282',
  '东乡族': 'mz_283',
  '纳西族': 'mz_284',
  '景颇族': 'mz_285',
  '柯尔克孜族': 'mz_286',
  '土族': 'mz_287',
  '达斡尔族': 'mz_288',
  '仫佬族': 'mz_289',
  '羌族': 'mz_290',
  '布朗族': 'mz_291',
  '撒拉族': 'mz_292',
  '毛南族': 'mz_293',
  '仡佬族': 'mz_294',
  '锡伯族': 'mz_295',
  '阿昌族': 'mz_296',
  '普米族': 'mz_297',
  '塔吉克族': 'mz_298',
  '怒族': 'mz_299',
  '乌孜别克族': 'mz_300',
  '俄罗斯族': 'mz_301',
  '鄂温克族': 'mz_302',
  '德昂族': 'mz_303',
  '保安族': 'mz_304',
  '裕固族': 'mz_305',
  '京族': 'mz_306',
  '塔塔尔族': 'mz_307',
  '独龙族': 'mz_308',
  '鄂伦春族': 'mz_309',
  '赫哲族': 'mz_310',
  '门巴族': 'mz_311',
  '珞巴族': 'mz_312',
  '基诺族': 'mz_313',
  '其他': 'mz_314',
};

const Map<String, String> _kPoliticalToCode = {
  '中共党员': 'lz_zzmm_315',
  '党员': 'lz_zzmm_315',
  '中共预备党员': 'lz_zzmm_1584',
  '共青团员': 'lz_zzmm_316',
  '民革党员': 'lz_zzmm_1618',
  '民盟盟员': 'lz_zzmm_1619',
  '民建会员': 'lz_zzmm_1620',
  '民进会员': 'lz_zzmm_1621',
  '农工党党员': 'lz_zzmm_1622',
  '致公党党员': 'lz_zzmm_1623',
  '九三学社社员': 'lz_zzmm_1624',
  '台盟盟员': 'lz_zzmm_1625',
  '无党派人士': 'lz_zzmm_862',
  '群众': 'lz_zzmm_318',
};

const Map<String, String> _kEducationToCode = {
  '无': 'xl_1588',
  '博士研究生': 'xl_250',
  '博士': 'xl_250',
  '硕士研究生': 'xl_251',
  '硕士': 'xl_251',
  '研究生': 'xl_251',
  '大学本科': 'xl_252',
  '本科': 'xl_252',
  '大专': 'xl_253',
  '大学专科': 'xl_253',
  '专科': 'xl_253',
  '中专': 'xl_254',
  '高中': 'xl_255',
  '初中以下': 'xl_256',
  '初中及以下': 'xl_256',
  '初中': 'xl_256',
};

const Map<String, String> _kRankToCode = {
  '省部级及以上': 'rank_331',
  '省部级以上': 'rank_331',
  '省部级': 'rank_332',
  '正省部级': 'rank_331',
  '副省部级': 'rank_332',
  '厅局级': 'rank_333',
  '正厅局级': 'rank_333',
  '副厅局级': 'rank_333',
  '正地厅级': 'rank_333',
  '副地厅级': 'rank_333',
  '副局级': 'rank_333',
  '县处级': 'rank_334',
  '正县处级': 'rank_334',
  '副县处级': 'rank_334',
  '乡科级': 'rank_335',
  '正乡科级': 'rank_335',
  '副乡科级': 'rank_335',
  '一般干部': 'rank_336',
  '科员': 'rank_336',
  '股级': 'rank_336',
  '其他': 'rank_337',
};

const Map<String, String> _kResumeRankToCode = {
  '厅局级': 'cluerank_740',
  '县处级': 'cluerank_741',
  '乡科级': 'cluerank_742',
  '一般干部': 'cluerank_743',
  '其他': 'cluerank_744',
};

const Map<String, String> _kRankPositionToCode = {
  '现职': 'rank_position_9231',
  '前任职': 'rank_position_9232',
  '退休': 'rank_position_9233',
};

const Map<String, String> _kCadreTypeToCode = {
  '省管干部': 'gbglqx_455',
  '市管干部': 'gbglqx_456',
  '县管干部': 'gbglqx_457',
  '均不是': 'gbglqx_458',
};

const Map<String, String> _kRelationToCode = {
  '父母': 'family_type_1329',
  '父亲': 'family_type_1329',
  '母亲': 'family_type_1329',
  '岳父母（公婆）': 'family_type_1330',
  '岳父母(公婆)': 'family_type_1330',
  '岳父母': 'family_type_1330',
  '公婆': 'family_type_1330',
  '岳父': 'family_type_1330',
  '岳母': 'family_type_1330',
  '兄弟姐妹': 'family_type_1331',
  '兄': 'family_type_1331',
  '弟': 'family_type_1331',
  '姐': 'family_type_1331',
  '妹': 'family_type_1331',
  '配偶': 'family_type_1332',
  '丈夫': 'family_type_1332',
  '妻子': 'family_type_1332',
  '子女': 'family_type_1333',
  '儿子': 'family_type_1333',
  '女儿': 'family_type_1333',
  '子女配偶': 'family_type_1334',
  '儿媳': 'family_type_1334',
  '女婿': 'family_type_1334',
  '其他': 'family_type_1335',
};

const Map<String, String> _kYesNoTo01 = {
  '是': '1',
  '否': '0',
};

const Map<String, String> _kMarriageToCode = {
  '未婚': 'marriage_1296',
  '已婚': 'marriage_1298',
  '离异': 'marriage_1299',
  '丧偶': 'marriage_1300',
};

const Map<String, String> _kChangeFlagToCode = {
  '无变化': 'ywbh_4016',
  '有变化': 'ywbh_4017',
};

const Map<String, String> _kChangeStatusToCode = {
  '结婚': 'bhzt_01',
  '离婚': 'bhzt_02',
  '丧偶': 'bhzt_03',
  '再婚': 'bhzt_04',
};

const Map<String, String> _kAssessToCode = {
  '优秀': 'assess_1387',
  '称职（合格）': 'assess_1388',
  '称职': 'assess_1388',
  '合格': 'assess_1388',
  '基本称职（基本合格）': 'assess_1389',
  '基本称职': 'assess_1389',
  '基本合格': 'assess_1389',
  '不称职（不合格）': 'assess_1390',
  '不称职': 'assess_1390',
  '不合格': 'assess_1390',
  '不定等次': 'assess_1391',
};

const Map<String, String> _kFirstHandToCode = {
  '是': 'first_hand_type_01',
  '否': 'first_hand_type_02',
};

const Map<String, String> _kIsTeamToCode = {
  '是': 'is_team_1381',
  '否': 'is_team_1382',
};

const Map<String, String> _kNpcToCode = {
  '否': 'deputy_1498',
  '全国人大代表': 'deputy_359',
  '省级人大代表': 'deputy_360',
  '市级人大代表': 'deputy_361',
  '县级人大代表': 'deputy_362',
  '乡级人大代表': 'deputy_363',
};

const Map<String, String> _kPoliticalAdvisorsToCode = {
  '否': 'commissioner_1499',
  '全国政协委员': 'commissioner_365',
  '省级政协委员': 'commissioner_366',
  '市级政协委员': 'commissioner_367',
  '县级政协委员': 'commissioner_368',
};

const Map<String, String> _kCcpRepToCode = {
  '否': 'ccp_representative_1561',
  '全国党代会代表': 'ccp_representative_1562',
  '省级党代会代表': 'ccp_representative_1563',
  '市级党代会代表': 'ccp_representative_1564',
  '县级党代会代表': 'ccp_representative_1565',
  '乡级党代会代表': 'ccp_representative_1566',
};

const Map<String, String> _kPccmToCode = {
  '否': 'pccm_1501',
  '省委委员': 'pccm_1504',
  '省委候补委员': 'pccm_1505',
  '市委委员': 'pccm_1506',
  '市委候补委员': 'pccm_1507',
  '县委委员': 'pccm_1508',
  '县委候补委员': 'pccm_1509',
  '乡镇党委委员': 'pccm_1510',
};

const Map<String, String> _kDiccmToCode = {
  '否': 'diccm_1512',
  '省纪委委员': 'diccm_1514',
  '市纪委委员': 'diccm_1515',
  '县纪委委员': 'diccm_1516',
  '乡镇纪委委员': 'diccm_1517',
};

const Map<String, String> _kSecondSuperviseToCode = {
  '公务员及参公管理人员': 'second_supervisory_1505',
  '授权或受委托从事公务人员': 'second_supervisory_1506',
  '国有企业管理人员': 'second_supervisory_1507',
  '公办事业单位管理人员': 'second_supervisory_1508',
  '自治组织管理人员': 'second_supervisory_1509',
  '其他履行公职人员': 'second_supervisory_1510',
  '非监察对象': 'second_supervisory_1514',
  '否': 'second_supervisory_1514',
  '无': 'second_supervisory_1514',
};

bool _isNumericInnerCode(String code) =>
    code.length >= 4 && code.length % 4 == 0 && RegExp(r'^\d+$').hasMatch(code);

/// 将任意内部档案记录（内网导入 / Excel 导入 / 个人填报新建）规范化为
/// 严格兼容内网 1.1.0 单机版数据包规范的 JSON 对象：
/// - 顶层固定 51 个键：`PersonInfo` + 48 个标准章节数组 + `innerCode` + `registerTime`（字符串）；
/// - 剥离 `_source`、`ExcelSheets`、`delFlag`、`registerYear` 等非内网字段；
/// - 将「无此情况」占位行转为 `[]`，为所有实体与子表行补齐 `id`/`personId`/`deleteStatus`/`useFlag`；
/// - 若已有关联组织编码（4 位递进数字编码），自动反填 `lzInnerCode`/`parentInnerCode`/`branchCode1..8`；
/// - 将已知中文枚举值转为内网字典码（已有字典码原样保留）。
Map<String, dynamic> normalizeRecordForIntranetExport(
  Map<String, dynamic> rawRecord, {
  String? orgCode,
  OrganizationIndex? orgIndex,
  DateTime? nowOverride,
}) {
  final now = nowOverride ?? DateTime.now();
  final nowIso = _formatIntranetDateTime(now);
  final rawRegisterTime =
      rawRecord['registerTime'] ??
      (rawRecord['PersonInfo'] is Map
          ? (rawRecord['PersonInfo'] as Map)['registerTime']
          : null);
  final registerTimeStr = (rawRegisterTime != null &&
          rawRegisterTime.toString().trim().isNotEmpty)
      ? rawRegisterTime.toString().trim()
      : now.millisecondsSinceEpoch.toString();

  final rawInfo = rawRecord['PersonInfo'] is Map
      ? Map<String, dynamic>.from(rawRecord['PersonInfo'] as Map)
      : <String, dynamic>{};

  // 1. 构建 67 字段标准 PersonInfo（保留已有内网字段与字典码，清理内部字段与中文键）
  final personId = (rawInfo['id'] ?? '').toString().trim().isNotEmpty
      ? rawInfo['id'].toString().trim()
      : _generateIntranetShortId();
  final personInnerCode =
      (rawInfo['personInnerCode'] ?? '').toString().trim().isNotEmpty
          ? rawInfo['personInnerCode'].toString().trim()
          : _generateIntranetShortId();
  final creatorId = (rawInfo['creatorId'] ?? '').toString().trim();
  final updatorId = (rawInfo['updatorId'] ?? creatorId).toString().trim();
  final createTime = (rawInfo['createTime'] ?? '').toString().trim().isNotEmpty
      ? rawInfo['createTime'].toString().trim()
      : nowIso;
  final updateTime = (rawInfo['updateTime'] ?? '').toString().trim().isNotEmpty
      ? rawInfo['updateTime'].toString().trim()
      : nowIso;

  final personInfo = <String, dynamic>{};
  for (final key in kIntranetPersonInfoKeys) {
    final val = rawInfo[key];
    personInfo[key] = val ?? '';
  }

  // 兼容中文键「分管内容」-> cantonalCont
  if ((personInfo['cantonalCont'] ?? '').toString().trim().isEmpty &&
      (rawInfo['分管内容'] ?? '').toString().trim().isNotEmpty) {
    personInfo['cantonalCont'] = rawInfo['分管内容'].toString().trim();
  }

  // 基础身份与工作单位兜底
  final parentBranchName =
      (personInfo['parentBranchName'] ?? '').toString().trim();
  if ((personInfo['workUnit'] ?? '').toString().trim().isEmpty &&
      parentBranchName.isNotEmpty) {
    personInfo['workUnit'] = parentBranchName;
  }

  // 根据归属组织节点自动补全 lzInnerCode / parentInnerCode / branchCode1..8
  var lzInnerCode = (personInfo['lzInnerCode'] ?? '').toString().trim();
  if (lzInnerCode.isEmpty &&
      orgCode != null &&
      _isNumericInnerCode(orgCode.trim())) {
    lzInnerCode = orgCode.trim();
    personInfo['lzInnerCode'] = lzInnerCode;
  }
  if ((personInfo['parentInnerCode'] ?? '').toString().trim().isEmpty &&
      lzInnerCode.isNotEmpty) {
    String? parentCode = orgIndex?.parents[lzInnerCode];
    if (parentCode == null && lzInnerCode.length > 4) {
      parentCode = lzInnerCode.substring(0, lzInnerCode.length - 4);
    }
    if (parentCode != null && parentCode.isNotEmpty) {
      personInfo['parentInnerCode'] = parentCode;
    }
  }
  if (_isNumericInnerCode(lzInnerCode)) {
    final levels = lzInnerCode.length ~/ 4;
    for (var lvl = 1; lvl <= 8; lvl++) {
      final bk = 'branchCode$lvl';
      if ((personInfo[bk] ?? '').toString().trim().isEmpty) {
        if (lvl <= levels) {
          personInfo[bk] = lzInnerCode.substring(0, lvl * 4);
        } else if (lvl == 8 && levels > 0) {
          personInfo[bk] = lzInnerCode.padRight(32, ' ');
        }
      }
    }
  }

  // 系统必填元字段默认值
  personInfo['id'] = personId;
  personInfo['personInnerCode'] = personInnerCode;
  personInfo['registerTime'] = registerTimeStr;
  personInfo['createTime'] = createTime;
  personInfo['updateTime'] = updateTime;
  personInfo['creatorId'] = creatorId;
  personInfo['updatorId'] = updatorId;
  if ((personInfo['archived'] ?? '').toString().trim().isEmpty) {
    personInfo['archived'] = 'archived_01';
  }
  if ((personInfo['deleteStatus'] ?? '').toString().trim().isEmpty) {
    personInfo['deleteStatus'] = 'N';
  }
  if ((personInfo['useFlag'] ?? '').toString().trim().isEmpty) {
    personInfo['useFlag'] = 'Y';
  }
  if ((personInfo['newestFlag'] ?? '').toString().trim().isEmpty) {
    personInfo['newestFlag'] = 'Y';
  }
  if ((personInfo['onlyOneFlag'] ?? '').toString().trim().isEmpty) {
    personInfo['onlyOneFlag'] = 'Y';
  }
  if ((personInfo['isIntact'] ?? '').toString().trim().isEmpty) {
    personInfo['isIntact'] = 'Y';
  }
  if ((personInfo['isSecretNetworks'] ?? '').toString().trim().isEmpty) {
    personInfo['isSecretNetworks'] = 'N';
  }
  if ((personInfo['identityImported'] ?? '').toString().trim().isEmpty) {
    personInfo['identityImported'] = 'Y';
  }
  if ((personInfo['yearTime'] ?? '').toString().trim().isEmpty) {
    personInfo['yearTime'] = '${now.year}';
  }
  if (personInfo['orderNum'] is! int) {
    personInfo['orderNum'] =
        int.tryParse(personInfo['orderNum'].toString()) ?? 99999;
  }
  if (personInfo['sortOrder'] is! int) {
    personInfo['sortOrder'] =
        int.tryParse(personInfo['sortOrder'].toString()) ?? 0;
  }
  if (personInfo['cadreTypeCode'] is! int) {
    personInfo['cadreTypeCode'] =
        int.tryParse(personInfo['cadreTypeCode'].toString()) ?? 0;
  }

  // 已知枚举中文 -> 内网字典码转换
  personInfo['sex'] = _mapEnumValue(personInfo['sex'].toString(), _kSexToCode);
  personInfo['idCardType'] = _mapEnumValue(
    personInfo['idCardType'].toString().trim().isEmpty
        ? '居民身份证'
        : personInfo['idCardType'].toString(),
    _kIdCardTypeToCode,
  );
  personInfo['nation'] =
      _mapEnumValue(personInfo['nation'].toString(), _kNationToCode);
  personInfo['politicalVisage'] = _mapEnumValue(
    personInfo['politicalVisage'].toString(),
    _kPoliticalToCode,
  );
  personInfo['rank'] =
      _mapEnumValue(personInfo['rank'].toString(), _kRankToCode);
  personInfo['rankPosition'] = _mapEnumValue(
    personInfo['rankPosition'].toString(),
    _kRankPositionToCode,
  );
  personInfo['cadreType'] =
      _mapEnumValue(personInfo['cadreType'].toString(), _kCadreTypeToCode);
  personInfo['timeEducation'] = _mapEnumValue(
    personInfo['timeEducation'].toString(),
    _kEducationToCode,
  );
  personInfo['jobEducation'] = _mapEnumValue(
    personInfo['jobEducation'].toString(),
    _kEducationToCode,
  );
  personInfo['isInspectionCadre'] = _mapEnumValue(
    personInfo['isInspectionCadre'].toString().trim().isEmpty
        ? '0'
        : personInfo['isInspectionCadre'].toString(),
    _kYesNoTo01,
  );
  personInfo['firstHandType'] = _mapEnumValue(
    personInfo['firstHandType'].toString(),
    _kFirstHandToCode,
  );
  personInfo['isTeam'] =
      _mapEnumValue(personInfo['isTeam'].toString(), _kIsTeamToCode);
  personInfo['npc'] =
      _mapEnumValue(personInfo['npc'].toString(), _kNpcToCode);
  personInfo['politicalAdvisors'] = _mapEnumValue(
    personInfo['politicalAdvisors'].toString(),
    _kPoliticalAdvisorsToCode,
  );
  personInfo['ccpRepresentative'] = _mapEnumValue(
    personInfo['ccpRepresentative'].toString(),
    _kCcpRepToCode,
  );
  personInfo['pccm'] =
      _mapEnumValue(personInfo['pccm'].toString(), _kPccmToCode);
  personInfo['diccm'] =
      _mapEnumValue(personInfo['diccm'].toString(), _kDiccmToCode);
  personInfo['secondSupervise'] = _mapEnumValue(
    personInfo['secondSupervise'].toString(),
    _kSecondSuperviseToCode,
  );

  // 2. 规范化全部 48 个标准章节数组
  final normalized = <String, dynamic>{
    for (final sec in kIntranetSectionKeys) sec: <Map<String, dynamic>>[],
    'PersonInfo': personInfo,
    'innerCode': (rawRecord['innerCode'] ?? '').toString(),
    'registerTime': registerTimeStr,
  };

  for (final sec in kIntranetSectionKeys) {
    final rawList = rawRecord[sec];
    if (rawList is! List || rawList.isEmpty || isSectionMarkedNone(rawList)) {
      normalized[sec] = <Map<String, dynamic>>[];
      continue;
    }

    final cleanRows = <Map<String, dynamic>>[];
    for (var i = 0; i < rawList.length; i++) {
      final item = rawList[i];
      if (item is! Map) continue;
      final src = Map<String, dynamic>.from(item);
      src.remove('_source');

      // 跳过空行或仅含「无此情况」占位行
      final nonEmptyValues = src.values
          .map((v) => (v ?? '').toString().trim())
          .where((v) => v.isNotEmpty)
          .toList();
      if (nonEmptyValues.isEmpty) continue;
      if (nonEmptyValues.length == 1 &&
          nonEmptyValues.first == kNoSituationText) {
        continue;
      }

      final row = _normalizeSectionRow(
        sectionKey: sec,
        rawRow: src,
        personId: personId,
        sortOrder: i,
        creatorId: creatorId,
        updatorId: updatorId,
        nowIso: nowIso,
      );
      if (row != null) {
        cleanRows.add(row);
      }
    }
    normalized[sec] = cleanRows;
  }

  return normalized;
}

Map<String, dynamic>? _normalizeSectionRow({
  required String sectionKey,
  required Map<String, dynamic> rawRow,
  required String personId,
  required int sortOrder,
  required String creatorId,
  required String updatorId,
  required String nowIso,
}) {
  final row = <String, dynamic>{};

  // 先做已知章节中文字段名 -> 内网英文字段名映射
  const sectionFieldAliases = <String, Map<String, String>>{
    'FamilyCar': {
      '车主': 'owner',
      '车辆号牌': 'carCode',
      '品牌型号': 'carType',
      '购车时间': 'tradeTime',
      '购车价格': 'tradeEarnings',
    },
    'MarriageInfo': {
      'marriage': 'oldMarriage',
      '当前婚姻状况': 'oldMarriage',
      '本年度婚姻变化': 'changeFlag',
      '变化状态': 'changeStatus',
    },
    'YearCheckInfo': {
      '考核年度': 'yearTime',
      '考核等次': 'checkResult',
    },
    'PersonParttime': {
      '社会兼职单位名称': 'unitName',
    },
  };
  final aliases = sectionFieldAliases[sectionKey];

  for (final entry in rawRow.entries) {
    final rawKey = entry.key.trim();
    if (rawKey.isEmpty || rawKey == '_source') continue;
    final mappedKey = aliases?[rawKey] ?? rawKey;
    final val = entry.value;

    // 叙述类章节（述职述廉/其他说明/科研经费）把「内容」「内容无」等归并到 content
    if ((sectionKey == 'LeaderReportOnWorkAndMorality' ||
            sectionKey == 'ExplainToTtheOrganization' ||
            sectionKey == 'ResearchFunds') &&
        mappedKey != 'content' &&
        (mappedKey.contains('内容') || mappedKey == 'remark')) {
      final text = (val ?? '').toString().trim();
      if (text.isNotEmpty &&
          text != kNoSituationText &&
          (row['content'] ?? '').toString().trim().isEmpty) {
        row['content'] = text;
      }
      continue;
    }

    // 仅保留英文/ASCII 字段键，避免 Excel 原始中文列头破坏内网 Java 实体反序列化
    if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(mappedKey)) {
      continue;
    }
    row[mappedKey] = val ?? '';
  }

  // 若清洗后没有任何业务字段，则丢弃该脏行
  const metaKeys = {
    'id',
    'personId',
    'createTime',
    'updateTime',
    'creatorId',
    'updatorId',
    'deleteStatus',
    'useFlag',
    'sortOrder',
  };
  final hasBusinessValue = row.entries.any(
    (e) =>
        !metaKeys.contains(e.key) && (e.value ?? '').toString().trim().isNotEmpty,
  );
  if (!hasBusinessValue) return null;

  // 特定章节枚举值转为内网字典码
  switch (sectionKey) {
    case 'FamilyInfo':
      if (row.containsKey('relation')) {
        row['relation'] =
            _mapEnumValue(row['relation'].toString(), _kRelationToCode);
      }
      if (row.containsKey('cardType')) {
        row['cardType'] =
            _mapEnumValue(row['cardType'].toString(), _kIdCardTypeToCode);
      }
      if (row.containsKey('politicalVisage')) {
        row['politicalVisage'] = _mapEnumValue(
          row['politicalVisage'].toString(),
          _kPoliticalToCode,
        );
      }
      if (row.containsKey('education')) {
        row['education'] =
            _mapEnumValue(row['education'].toString(), _kEducationToCode);
      }
      if (row.containsKey('rank')) {
        row['rank'] = _mapEnumValue(row['rank'].toString(), _kRankToCode);
      }
      if (row.containsKey('relativesWorkInTheUnit')) {
        row['relativesWorkInTheUnit'] = _mapEnumValue(
          row['relativesWorkInTheUnit'].toString(),
          _kYesNoTo01,
        );
      }
    case 'ResumeInfo':
      if (row.containsKey('rank')) {
        row['rank'] =
            _mapEnumValue(row['rank'].toString(), _kResumeRankToCode);
      }
    case 'MarriageInfo':
      if (row.containsKey('oldMarriage')) {
        row['oldMarriage'] =
            _mapEnumValue(row['oldMarriage'].toString(), _kMarriageToCode);
      }
      if (row.containsKey('changeFlag')) {
        row['changeFlag'] =
            _mapEnumValue(row['changeFlag'].toString(), _kChangeFlagToCode);
      }
      if (row.containsKey('changeStatus')) {
        row['changeStatus'] =
            _mapEnumValue(row['changeStatus'].toString(), _kChangeStatusToCode);
      }
    case 'YearCheckInfo':
      if (row.containsKey('checkResult')) {
        row['checkResult'] =
            _mapEnumValue(row['checkResult'].toString(), _kAssessToCode);
      }
  }

  // 补齐内网子表必需的系统元数据
  if ((row['id'] ?? '').toString().trim().isEmpty) {
    row['id'] = _generateIntranetShortId();
  }
  row['personId'] = personId;
  if ((row['deleteStatus'] ?? '').toString().trim().isEmpty) {
    row['deleteStatus'] = 'N';
  }
  if ((row['useFlag'] ?? '').toString().trim().isEmpty) {
    row['useFlag'] = 'Y';
  }
  if (row['sortOrder'] is! int) {
    row['sortOrder'] = int.tryParse(row['sortOrder'].toString()) ?? sortOrder;
  }
  if ((row['createTime'] ?? '').toString().trim().isEmpty) {
    row['createTime'] = nowIso;
  }
  if ((row['updateTime'] ?? '').toString().trim().isEmpty) {
    row['updateTime'] = nowIso;
  }
  row.putIfAbsent('creatorId', () => creatorId);
  row.putIfAbsent('updatorId', () => updatorId);

  return row;
}
