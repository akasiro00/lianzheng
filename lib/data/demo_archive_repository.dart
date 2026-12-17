import 'dart:convert';
import 'dart:math';

import '../codec/excel_codec.dart';
import '../config/required_rules.dart';
import '../domain/identity.dart';
import '../domain/kinship.dart';
import '../domain/models.dart';
import '../domain/organization.dart';
import '../domain/progress.dart';
import 'archive_repository.dart';

/// 阶段一高仿真内存仓储。
///
/// 全部数据为合成本地虚构数据（合法校验位身份证号、跨自然年提交记录、
/// 多级组织机构树与双向亲属追查链），用于在正式 SQLite 接入前完整验收 UI 与规则。
class DemoArchiveRepository implements ArchiveRepository {
  DemoArchiveRepository({DateTime? clock})
    : _clock = clock ?? DateTime.now() {
    _seed();
  }

  final DateTime _clock;
  OrgNode? _orgRoot;
  late OrganizationIndex _orgIndex;
  late RequiredRules _rules;

  final Map<String, PersonRecord> _people = {};
  final Map<String, List<VersionRecord>> _versions = {};
  final List<SubmissionRecord> _submissions = [];
  Map<String, dynamic> _draft = {'PersonInfo': <String, dynamic>{}};

  int _nextVersionId = 1;
  int _nextSubmissionId = 1;

  void _seed() {
    _rules = RequiredRules.defaults(year: _clock.year);
    _orgRoot = _buildDemoOrgTree();
    _orgIndex = OrganizationIndex(_orgRoot);

    final rng = Random(202607);
    final units = <(String, List<String>)>[
      ('纪委监委', ['班子成员', '办公室', '党风政风监督室', '案件监督管理室']),
      ('党委机构', ['县委办公室', '组织部', '宣传部', '统战部']),
      ('人大机构', ['人大常委会办公室', '法制工作委员会']),
      ('政府机构', ['县政府办公室', '发改委', '财政局', '住建局', '农业农村局']),
      ('政协机构', ['政协办公室', '提案委员会']),
      ('法检机构', ['县人民法院', '县人民检察院']),
      ('群团组织', ['县总工会', '团县委', '县妇联']),
      ('企事业单位', ['县融媒体中心', '县国有资产运营公司']),
      ('乡（镇、街道）', ['金川镇', '三湖镇', '大洋洲镇', '黎山林场']),
    ];

    const surnames = ['张', '李', '王', '刘', '陈', '杨', '赵', '黄', '周', '吴', '徐', '孙', '胡', '朱', '高', '林'];
    const givenNames = ['明远', '清宁', '文博', '思涵', '建国', '志强', '海燕', '伟峰', '晓敏', '国栋', '俊杰', '丽华'];
    const rankJobs = <(String, String)>[
      ('县处级', '主要负责人'),
      ('县处级', '班子成员'),
      ('乡科级', '部门负责人'),
      ('乡科级', '副职'),
      ('一般干部', '业务骨干'),
      ('一般干部', '工作人员'),
    ];

    final generated = <Map<String, dynamic>>[];
    const totalDemoPeople = 48;

    for (var i = 0; i < totalDemoPeople; i++) {
      final (unitName, depts) = units[i % units.length];
      final deptName = i == totalDemoPeople - 1 ? '历史遗留部门' : depts[(i ~/ units.length) % depts.length];
      final resolvedUnit = i == totalDemoPeople - 1 ? '未归档外部单位' : unitName;

      final birthYear = i < 10
          ? 1970 + (i % 9)
          : i < 20
          ? 1990 + (i % 8)
          : 1976 + (i % 18);
      final birth = DateTime(birthYear, (i % 12) + 1, (i % 27) + 1);
      final idCard = buildSyntheticIdCard(birth, i + 1);
      final name = '${surnames[i % surnames.length]}${givenNames[(i * 3) % givenNames.length]}';
      final (rank, job) = rankJobs[i % rankJobs.length];

      final info = <String, dynamic>{
        'name': name,
        'idCardType': '身份证',
        'idCard': idCard,
        'sex': i % 2 == 0 ? '男' : '女',
        'birth': '${birth.year}-${birth.month.toString().padLeft(2, '0')}',
        'nation': '汉族',
        'origin': '江西新干',
        'politicalVisage': i % 4 == 0 ? '群众' : '中共党员',
        'joinPartyTime': i % 4 == 0 ? '' : '${birthYear + 23}-06',
        'parentBranchName': resolvedUnit,
        'lzBranchName': deptName,
        'isTeam': rank == '县处级' ? '是' : '否',
        'firstHandType': job == '主要负责人' ? '是' : '否',
        'joinWorkTime': '${birthYear + 22}-08',
        'health': '良好',
        'mobilePhone': '1380000${(i + 1000).toString()}',
        'job': job,
        'rank': rank,
        'rankPosition': '现职',
        'isInspectionCadre': unitName == '纪委监委' ? '是' : '否',
        'secondSupervise': '公务员及参公管理人员',
        'cadreType': rank == '县处级' ? '市管干部' : '县管干部',
        'timeEducation': '大学本科',
        'birthplace': '江西吉安',
        'address': '新干县金川大道${i + 10}号',
      };

      generated.add(info);
    }

    final currentYear = _clock.year;
    final lastYear = currentYear - 1;

    for (var i = 0; i < generated.length; i++) {
      final info = generated[i];
      final number = info['idCard'] as String;
      final unit = info['parentBranchName'] as String;
      final dept = info['lzBranchName'] as String;
      final orgCode = _orgIndex.match(unit, dept);

      // 每 8 人中有 1 人设为“待补详表”（仅名单建档，进度 0%）
      final isPending = i % 8 == 7;

      // 构造丰富的多层跨据点亲属关系，便于星图演示「1层/2层/3层/全网」「设为中心」「高亮交叉网」
      final familyRows = <Map<String, dynamic>>[];
      if (i == 0) {
        // 核心据点：关联配偶(主档)、父母(主档)、子女(主档)、岳父母(主档交叉)、未建主档亲属分支
        for (final (rel, targetIdx) in const [
          ('父母', 1),
          ('配偶', 2),
          ('子女', 3),
          ('子女配偶', 4),
        ]) {
          final target = generated[targetIdx];
          familyRows.add({
            'relation': rel,
            'name': target['name'],
            'cardType': '身份证',
            'idCard': target['idCard'],
            'politicalVisage': target['politicalVisage'],
            'workUnit': target['parentBranchName'],
            'job': target['job'],
            'rank': target['rank'],
          });
        }
        familyRows.add({
          'relation': '兄弟姐妹',
          'name': '张晓峰',
          'cardType': '身份证',
          'idCard': buildSyntheticIdCard(DateTime(1975, 4, 12), 951),
          'politicalVisage': '群众',
          'workUnit': '县城某商贸公司',
          'job': '经理',
          'rank': '一般干部',
        });
      } else if (i == 1) {
        // 父母据点：回连核心与跨据点关联配偶(2)与子女(3)，并带未建主档分支
        for (final (rel, targetIdx) in const [
          ('子女', 0),
          ('父母', 2),
          ('子女', 3),
        ]) {
          final target = generated[targetIdx];
          familyRows.add({
            'relation': rel,
            'name': target['name'],
            'cardType': '身份证',
            'idCard': target['idCard'],
            'politicalVisage': target['politicalVisage'],
            'workUnit': target['parentBranchName'],
            'job': target['job'],
            'rank': target['rank'],
          });
        }
        familyRows.add({
          'relation': '子女',
          'name': '张敏',
          'cardType': '身份证',
          'idCard': buildSyntheticIdCard(DateTime(1982, 8, 18), 952),
          'politicalVisage': '群众',
          'workUnit': '县实验中学',
          'job': '教师',
          'rank': '一般干部',
        });
      } else if (i == 2) {
        // 配偶据点：与核心(0)、跨据点(4)形成交叉网，并挂 2 个未建主档亲属分支
        for (final (rel, targetIdx) in const [
          ('配偶', 0),
          ('兄弟姐妹', 4),
          ('子女', 5),
        ]) {
          final target = generated[targetIdx];
          familyRows.add({
            'relation': rel,
            'name': target['name'],
            'cardType': '身份证',
            'idCard': target['idCard'],
            'politicalVisage': target['politicalVisage'],
            'workUnit': target['parentBranchName'],
            'job': target['job'],
            'rank': target['rank'],
          });
        }
        familyRows.add({
          'relation': '父母',
          'name': '吴晓峰',
          'cardType': '身份证',
          'idCard': buildSyntheticIdCard(DateTime(1955, 3, 21), 953),
          'politicalVisage': '群众',
          'workUnit': '退休',
          'job': '退休人员',
          'rank': '一般干部',
        });
        familyRows.add({
          'relation': '子女',
          'name': '吴晓敏',
          'cardType': '身份证',
          'idCard': buildSyntheticIdCard(DateTime(1998, 11, 6), 954),
          'politicalVisage': '共青团员',
          'workUnit': '县城某科技公司',
          'job': '职员',
          'rank': '一般干部',
        });
      } else if (i == 3) {
        // 子女据点：跨据点连接(4)与外延二层(10)，带未建主档旁系
        for (final (rel, targetIdx) in const [
          ('父母', 0),
          ('兄弟姐妹', 4),
          ('配偶', 10),
        ]) {
          final target = generated[targetIdx];
          familyRows.add({
            'relation': rel,
            'name': target['name'],
            'cardType': '身份证',
            'idCard': target['idCard'],
            'politicalVisage': target['politicalVisage'],
            'workUnit': target['parentBranchName'],
            'job': target['job'],
            'rank': target['rank'],
          });
        }
        familyRows.add({
          'relation': '兄弟姐妹',
          'name': '李芳',
          'cardType': '身份证',
          'idCard': buildSyntheticIdCard(DateTime(1993, 6, 9), 955),
          'politicalVisage': '群众',
          'workUnit': '县医院',
          'job': '护士',
          'rank': '一般干部',
        });
      } else if (i == 4) {
        // 跨据点节点：连接核心(0)、配偶(2)并挂未建主档子女
        for (final (rel, targetIdx) in const [
          ('岳父母（公婆）', 0),
          ('兄弟姐妹', 2),
        ]) {
          final target = generated[targetIdx];
          familyRows.add({
            'relation': rel,
            'name': target['name'],
            'cardType': '身份证',
            'idCard': target['idCard'],
            'politicalVisage': target['politicalVisage'],
            'workUnit': target['parentBranchName'],
            'job': target['job'],
            'rank': target['rank'],
          });
        }
        familyRows.add({
          'relation': '子女',
          'name': '孙丽',
          'cardType': '身份证',
          'idCard': buildSyntheticIdCard(DateTime(2001, 2, 14), 956),
          'politicalVisage': '共青团员',
          'workUnit': '某高校',
          'job': '在读',
          'rank': '一般干部',
        });
      } else if (i < 10) {
        final child = generated[i + 10];
        familyRows.add({
          'relation': '子女',
          'name': child['name'],
          'cardType': '身份证',
          'idCard': child['idCard'],
          'politicalVisage': child['politicalVisage'],
          'workUnit': child['parentBranchName'],
          'job': child['job'],
          'rank': child['rank'],
        });
        // 额外挂一位未建主档的配偶节点
        familyRows.add({
          'relation': '配偶',
          'name': '林配${i + 1}',
          'cardType': '身份证',
          'idCard': buildSyntheticIdCard(DateTime(1976, 5, 10), 900 + i),
          'politicalVisage': '群众',
          'workUnit': '县城某企业',
          'job': '财务主管',
          'rank': '一般干部',
        });
      } else if (i < 20) {
        final parent = generated[i - 10];
        familyRows.add({
          'relation': '父母',
          'name': parent['name'],
          'cardType': '身份证',
          'idCard': parent['idCard'],
          'politicalVisage': parent['politicalVisage'],
          'workUnit': parent['parentBranchName'],
          'job': parent['job'],
          'rank': parent['rank'],
        });
        if (i == 10) {
          // 构成二级节点，同时触发反查
          final sibling = generated[20];
          familyRows.add({
            'relation': '兄弟姐妹',
            'name': sibling['name'],
            'cardType': '身份证',
            'idCard': sibling['idCard'],
            'politicalVisage': sibling['politicalVisage'],
            'workUnit': sibling['parentBranchName'],
            'job': sibling['job'],
            'rank': sibling['rank'],
          });
        }
      } else if (i == 20) {
        final sister = generated[10];
        familyRows.add({
          'relation': '兄弟姐妹',
          'name': sister['name'],
          'cardType': '身份证',
          'idCard': sister['idCard'],
          'politicalVisage': sister['politicalVisage'],
          'workUnit': sister['parentBranchName'],
          'job': sister['job'],
          'rank': sister['rank'],
        });
      } else {
        final peer = generated[(i + 1) % generated.length];
        familyRows.add({
          'relation': '兄弟姐妹',
          'name': peer['name'],
          'cardType': '身份证',
          'idCard': peer['idCard'],
          'workUnit': peer['parentBranchName'],
          'job': peer['job'],
          'rank': peer['rank'],
        });
      }

      if (isPending) {
        final createdAt = DateTime(lastYear, 11, 10 + (i % 15), 9, 30).toUtc().millisecondsSinceEpoch;
        _people[number] = PersonRecord(
          number: number,
          name: info['name'] as String,
          unit: unit,
          department: dept,
          job: info['job'] as String,
          rank: info['rank'] as String,
          orgCode: orgCode,
          rosterRegistered: true,
          progress: 0,
          rulesVersion: _rules.version,
          lastUpdatedUtcMs: createdAt,
        );
        continue;
      }

      // 根据序号构造不同完成度（100% / ~85% / ~62%），贴近设计图层次感
      final profileLevel = i % 3; // 0: 完整 100%，1: 约 85%，2: 约 62%
      final personInfo = Map<String, dynamic>.from(info);
      if (profileLevel == 2) {
        personInfo['mobilePhone'] = '';
        personInfo['origin'] = '';
        personInfo['nation'] = '';
      }

      final body = <String, dynamic>{
        'PersonInfo': personInfo,
        'ResumeInfo': [
          {
            'beginTime': personInfo['joinWorkTime'],
            'endTime': '2021-12',
            'unit': unit,
            'job': '工作人员',
            'rank': '一般干部',
          },
          {
            'beginTime': '2022-01',
            'endTime': '至今',
            'unit': unit,
            'job': personInfo['job'],
            'rank': personInfo['rank'],
          },
        ],
        'FamilyInfo': familyRows,
        'MarriageInfo': [
          {'marriage': i % 5 == 0 ? '未婚' : '已婚', 'changeFlag': '无变化'},
        ],
      };

      if (profileLevel <= 1) {
        body['YearCheckInfo'] = [
          {'yearTime': '$lastYear', 'checkResult': i % 4 == 0 ? '优秀' : '称职（合格）'},
        ];
        body['PayInfo'] = [
          {
            '工资（含津贴、补贴）（万元/全年）': (9.5 + rng.nextInt(6)).toStringAsFixed(1),
            '合计（万元/全年）': (11.2 + rng.nextInt(6)).toStringAsFixed(1),
          },
        ];
      }
      if (profileLevel == 0) {
        body['FamilyHouse'] = [
          {
            'familyNemberName': personInfo['name'],
            'familyNemberType': '本人',
            'propertySource': '购买',
            'houseAddress': personInfo['address'],
            'areaOfStructure': '${95 + (i % 45)}',
            'propertyType': '商品房',
          },
        ];
        body['FamilyCar'] = [
          {'remark': kNoSituationText},
        ];
        body['LeaderReportOnWorkAndMorality'] = [
          {'content': '严格落实党风廉政建设主体责任，按年度如实报告个人有关事项。'},
        ];
      }

      // 约 65% 的已归档人员在本年度有提交记录，其余为上年度提交（自然年口径清晰可验）
      final isUpdatedThisYear = i % 3 != 2;
      final lastYearMs = DateTime(lastYear, 9, 15 + (i % 12), 10, 20).toUtc().millisecondsSinceEpoch;
      final thisYearMs = DateTime(
        currentYear,
        max(1, min(_clock.month, 1 + (i % _clock.month))),
        min(25, 1 + (i % 24)),
        9 + (i % 8),
        15,
      ).toUtc().millisecondsSinceEpoch;

      final v1Id = _nextVersionId++;
      final v1 = VersionRecord(
        id: v1Id,
        number: number,
        digest: _digestOf(body, salt: 'v1'),
        body: _deepCopy(body),
        source: '${personInfo['name']}个人详表_$lastYear.xlsx',
        receivedAtUtcMs: lastYearMs,
      );

      final versions = <VersionRecord>[v1];
      _submissions.add(
        SubmissionRecord(
          id: _nextSubmissionId++,
          number: number,
          versionId: v1Id,
          source: v1.source,
          receivedAtUtcMs: lastYearMs,
        ),
      );

      var currentId = v1Id;
      var lastSubMs = lastYearMs;

      if (isUpdatedThisYear) {
        final v2Id = _nextVersionId++;
        final v2Body = _deepCopy(body);
        v2Body['ExplainToTtheOrganization'] = [
          {'content': '$currentYear 年度档案复核完成，内容属实。'},
        ];
        final v2 = VersionRecord(
          id: v2Id,
          number: number,
          digest: _digestOf(v2Body),
          body: v2Body,
          source: '${personInfo['name']}提交包_$currentYear.zip',
          receivedAtUtcMs: thisYearMs,
        );
        versions.insert(0, v2);
        currentId = v2Id;
        lastSubMs = thisYearMs;
        _submissions.add(
          SubmissionRecord(
            id: _nextSubmissionId++,
            number: number,
            versionId: v2Id,
            source: v2.source,
            receivedAtUtcMs: thisYearMs,
          ),
        );
      }

      _versions[number] = versions;
      final currentBody = versions.first.body;
      final progress = calculateProgress(currentBody, _rules).percentage;

      _people[number] = PersonRecord(
        number: number,
        name: info['name'] as String,
        unit: unit,
        department: dept,
        job: info['job'] as String,
        rank: info['rank'] as String,
        currentVersionId: currentId,
        orgCode: orgCode,
        rosterRegistered: i != totalDemoPeople - 2, // 留 1 条“名单未登记”样例
        progress: progress,
        rulesVersion: _rules.version,
        lastUpdatedUtcMs: lastSubMs,
        lastSubmissionUtcMs: lastSubMs,
      );
    }

    // 初始化个人填报演示草稿（默认约 68% 完成度，还原设计图效果）
    _draft = {
      'PersonInfo': <String, dynamic>{
        'name': '陈志明',
        'sex': '男',
        'birth': '1984-06',
        'nation': '汉族',
        'origin': '江西新干',
        'politicalVisage': '中共党员',
        'joinPartyTime': '2007-06',
        'parentBranchName': '纪委监委',
        'lzBranchName': '党风政风监督室',
        'isTeam': '否',
        'firstHandType': '否',
        'joinWorkTime': '2006-08',
        'health': '良好',
        'mobilePhone': '13800008866',
        'idCardType': '身份证',
        'idCard': buildSyntheticIdCard(DateTime(1984, 6, 18), 88),
        'job': '副主任',
        'rank': '乡科级',
      },
      'ResumeInfo': [
        {
          'beginTime': '2006-08',
          'endTime': '2018-05',
          'unit': '新干县金川镇人民政府',
          'job': '科员',
          'rank': '一般干部',
        },
        {
          'beginTime': '2018-06',
          'endTime': '至今',
          'unit': '纪委监委',
          'job': '副主任',
          'rank': '乡科级',
        },
      ],
      'FamilyInfo': [
        {
          'relation': '配偶',
          'name': '周晓燕',
          'cardType': '身份证',
          'idCard': buildSyntheticIdCard(DateTime(1986, 3, 12), 89),
          'politicalVisage': '中共党员',
          'workUnit': '县实验小学',
          'job': '教师',
          'rank': '一般干部',
        },
      ],
      'MarriageInfo': [
        {'marriage': '已婚', 'changeFlag': '无变化'},
      ],
    };
  }

  static OrgNode _buildDemoOrgTree() {
    return const OrgNode(
      code: 'xg-root',
      name: '新干县',
      type: 'group',
      children: [
        OrgNode(
          code: 'u-jw',
          name: '纪委监委',
          type: 'unit',
          children: [
            OrgNode(code: 'd-jw-bz', name: '班子成员', type: 'dept'),
            OrgNode(code: 'd-jw-bgs', name: '办公室', type: 'dept'),
            OrgNode(code: 'd-jw-df', name: '党风政风监督室', type: 'dept'),
            OrgNode(code: 'd-jw-aj', name: '案件监督管理室', type: 'dept'),
          ],
        ),
        OrgNode(
          code: 'u-dw',
          name: '党委机构',
          type: 'unit',
          children: [
            OrgNode(code: 'd-dw-bgs', name: '县委办公室', type: 'dept'),
            OrgNode(code: 'd-dw-zzb', name: '组织部', type: 'dept'),
            OrgNode(code: 'd-dw-xcb', name: '宣传部', type: 'dept'),
            OrgNode(code: 'd-dw-tzb', name: '统战部', type: 'dept'),
          ],
        ),
        OrgNode(
          code: 'u-rd',
          name: '人大机构',
          type: 'unit',
          children: [
            OrgNode(code: 'd-rd-bgs', name: '人大常委会办公室', type: 'dept'),
            OrgNode(code: 'd-rd-fz', name: '法制工作委员会', type: 'dept'),
          ],
        ),
        OrgNode(
          code: 'u-zf',
          name: '政府机构',
          type: 'unit',
          children: [
            OrgNode(code: 'd-zf-bgs', name: '县政府办公室', type: 'dept'),
            OrgNode(code: 'd-zf-fgw', name: '发改委', type: 'dept'),
            OrgNode(code: 'd-zf-czj', name: '财政局', type: 'dept'),
            OrgNode(code: 'd-zf-zjj', name: '住建局', type: 'dept'),
            OrgNode(code: 'd-zf-nyj', name: '农业农村局', type: 'dept'),
          ],
        ),
        OrgNode(
          code: 'u-zx',
          name: '政协机构',
          type: 'unit',
          children: [
            OrgNode(code: 'd-zx-bgs', name: '政协办公室', type: 'dept'),
            OrgNode(code: 'd-zx-ta', name: '提案委员会', type: 'dept'),
          ],
        ),
        OrgNode(
          code: 'u-fj',
          name: '法检机构',
          type: 'unit',
          children: [
            OrgNode(code: 'd-fj-fy', name: '县人民法院', type: 'dept'),
            OrgNode(code: 'd-fj-jcy', name: '县人民检察院', type: 'dept'),
          ],
        ),
        OrgNode(
          code: 'u-qt',
          name: '群团组织',
          type: 'unit',
          children: [
            OrgNode(code: 'd-qt-gh', name: '县总工会', type: 'dept'),
            OrgNode(code: 'd-qt-tqw', name: '团县委', type: 'dept'),
            OrgNode(code: 'd-qt-fl', name: '县妇联', type: 'dept'),
          ],
        ),
        OrgNode(
          code: 'u-qy',
          name: '企事业单位',
          type: 'unit',
          children: [
            OrgNode(code: 'd-qy-rmt', name: '县融媒体中心', type: 'dept'),
            OrgNode(code: 'd-qy-gz', name: '县国有资产运营公司', type: 'dept'),
          ],
        ),
        OrgNode(
          code: 'u-xz',
          name: '乡（镇、街道）',
          type: 'unit',
          children: [
            OrgNode(code: 'd-xz-jc', name: '金川镇', type: 'dept'),
            OrgNode(code: 'd-xz-sh', name: '三湖镇', type: 'dept'),
            OrgNode(code: 'd-xz-dyz', name: '大洋洲镇', type: 'dept'),
            OrgNode(code: 'd-xz-ls', name: '黎山林场', type: 'dept'),
          ],
        ),
      ],
    );
  }

  static String _digestOf(Map<String, dynamic> body, {String salt = ''}) {
    final raw = '$salt:${jsonEncode(body)}';
    var hash = 0x811c9dc5;
    for (final code in raw.codeUnits) {
      hash ^= code;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  static Map<String, dynamic> _deepCopy(Map<String, dynamic> input) {
    return jsonDecode(jsonEncode(input)) as Map<String, dynamic>;
  }

  @override
  Future<OrgNode?> loadOrganization() async => _orgRoot;

  final Map<String, OrgNameMapping> _orgMappings = {};

  Map<String, String> get _orgMappingMap => {
    for (final m in _orgMappings.values) m.normalizedKey: m.orgCode,
  };

  @override
  Future<List<OrgNameMapping>> loadOrgMappings() async {
    final list = _orgMappings.values.toList()
      ..sort((a, b) => b.updatedAtUtcMs.compareTo(a.updatedAtUtcMs));
    return list;
  }

  @override
  Future<void> saveOrgMappings(Map<String, String> rawNameToOrgCode) async {
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    var saved = 0;
    for (final entry in rawNameToOrgCode.entries) {
      final rawName = entry.key.trim();
      final code = entry.value.trim();
      if (rawName.isEmpty ||
          rawName == '（未填写单位）' ||
          isGenericOrgNodeName(rawName) ||
          code.isEmpty) {
        continue;
      }
      if (_orgRoot != null && !_orgIndex.targets.containsKey(code)) continue;
      final norm = normalizeOrgName(rawName);
      if (norm.isEmpty) continue;
      _orgMappings[norm] = OrgNameMapping(
        rawName: rawName,
        normalizedKey: norm,
        orgCode: code,
        updatedAtUtcMs: nowMs,
      );
      saved++;
    }
    if (saved > 0) {
      _recordEvent('save_org_mapping', '保存 $saved 条单位名称映射记忆', 'success');
    }
  }

  @override
  Future<void> deleteOrgMapping(String normalizedKey) async {
    if (_orgMappings.remove(normalizedKey.trim()) != null) {
      _recordEvent('delete_org_mapping', '删除 1 条单位名称映射记忆', 'success');
    }
  }

  @override
  Future<void> saveOrganization(
    OrgNode? root, {
    Set<String> deletedCodes = const {},
  }) async {
    if (root == null) {
      _orgRoot = null;
      _orgIndex = OrganizationIndex(null);
      for (final entry in _people.entries.toList()) {
        _people[entry.key] = entry.value.copyWith(
          clearOrgCode: true,
          clearAssignedOrgCode: true,
        );
      }
      await recalculateAllProgress(_rules);
      _recordEvent('manage_org', '清空组织机构树，全库人员转为未归属', 'success');
      return;
    }

    _orgIndex = OrganizationIndex(root);
    _orgRoot = root;
    final mapping = _orgMappingMap;
    for (final entry in _people.entries.toList()) {
      final p = entry.value;
      final isDeletedAssigned =
          p.assignedOrgCode != null && deletedCodes.contains(p.assignedOrgCode);
      final isDeletedOrg =
          p.orgCode != null && deletedCodes.contains(p.orgCode);
      if (isDeletedAssigned || isDeletedOrg) {
        _people[entry.key] = p.copyWith(
          clearOrgCode: true,
          clearAssignedOrgCode: true,
        );
        continue;
      }

      if (p.assignedOrgCode != null) {
        final t = _orgIndex.targets[p.assignedOrgCode!];
        if (t != null) {
          _people[entry.key] = p.copyWith(
            unit: t.unit,
            department: t.department.isNotEmpty ? t.department : p.department,
            orgCode: p.assignedOrgCode,
          );
        } else {
          _people[entry.key] = p.copyWith(
            clearOrgCode: true,
            clearAssignedOrgCode: true,
          );
        }
        continue;
      }

      if (p.orgCode != null && _orgIndex.targets.containsKey(p.orgCode)) {
        final t = _orgIndex.targets[p.orgCode!]!;
        _people[entry.key] = p.copyWith(
          unit: t.unit,
          department: t.department.isNotEmpty ? t.department : p.department,
          orgCode: p.orgCode,
        );
        continue;
      }

      final matched = _orgIndex.matchTarget(
        p.unit,
        p.department,
        contextHints: [
          (p.rosterDetails['address'] ?? '').toString(),
          (p.rosterDetails['originAddress'] ?? '').toString(),
          (p.rosterDetails['origin'] ?? '').toString(),
          (p.rosterDetails['birthplace'] ?? '').toString(),
        ],
        customMappings: mapping,
      );
      if (matched != null) {
        _people[entry.key] = p.copyWith(
          unit: matched.unit,
          department: matched.department.isNotEmpty ? matched.department : p.department,
          orgCode: matched.code,
        );
      } else {
        _people[entry.key] = p.copyWith(clearOrgCode: true);
      }
    }
    await recalculateAllProgress(_rules);
    _recordEvent('import_org', '更新组织机构树（${_orgIndex.nodeCount} 个节点）', 'success');
  }

  int? _statYearOverride;
  int _pageSize = 20;

  @override
  Future<RequiredRules> loadRequiredRules() async => _rules;

  @override
  Future<int?> loadStatYear() async => _statYearOverride;

  @override
  Future<void> saveStatYear(int? year) async {
    _statYearOverride = year;
  }

  @override
  Future<int> loadPageSize() async => _pageSize;

  @override
  Future<void> savePageSize(int pageSize) async {
    _pageSize = pageSize.clamp(1, 500);
  }

  @override
  Future<void> saveRequiredRules(RequiredRules rules) async {
    _rules = rules;
    await recalculateAllProgress(rules);
  }

  @override
  Future<List<PersonRecord>> listPeople() async {
    final list = _people.values.toList()
      ..sort((a, b) {
        final cmp = a.name.compareTo(b.name);
        return cmp != 0 ? cmp : a.number.compareTo(b.number);
      });
    return list;
  }

  @override
  Future<List<SubmissionRecord>> listSubmissions() async => List.unmodifiable(_submissions);

  @override
  Future<List<VersionRecord>> listVersions(String number) async {
    return List.unmodifiable(_versions[number] ?? const []);
  }

  @override
  Future<VersionRecord?> getCurrentVersion(String number) async {
    final person = _people[number];
    if (person?.currentVersionId == null) return null;
    final list = _versions[number];
    if (list == null) return null;
    for (final v in list) {
      if (v.id == person!.currentVersionId) return v;
    }
    return null;
  }

  @override
  Future<Map<String, VersionRecord>> getAllCurrentVersions() async {
    final result = <String, VersionRecord>{};
    for (final person in _people.values) {
      if (person.currentVersionId == null) continue;
      final list = _versions[person.number];
      if (list == null) continue;
      for (final v in list) {
        if (v.id == person.currentVersionId) {
          result[person.number] = v;
          break;
        }
      }
    }
    return result;
  }

  @override
  Future<PersonRecord> saveArchiveVersion({
    required String number,
    required Map<String, dynamic> body,
    required String source,
    DateTime? timestampUtc,
  }) async {
    final person = _people[number];
    if (person == null) {
      throw StateError('未找到该人员档案');
    }
    final copied = _deepCopy(body);
    final nowUtcMs = (timestampUtc ?? DateTime.now().toUtc()).millisecondsSinceEpoch;
    final digest = _digestOf(copied);
    final list = _versions.putIfAbsent(number, () => []);

    VersionRecord? existing;
    for (final v in list) {
      if (v.digest == digest) {
        existing = v;
        break;
      }
    }

    final int targetVersionId;
    if (existing != null) {
      targetVersionId = existing.id;
    } else {
      targetVersionId = _nextVersionId++;
      list.insert(
        0,
        VersionRecord(
          id: targetVersionId,
          number: number,
          digest: digest,
          body: copied,
          source: source,
          receivedAtUtcMs: nowUtcMs,
        ),
      );
    }

    // 无论版本内容是否去重，本次成功提交均写入提交事件，作为自然年本年度更新依据
    _submissions.add(
      SubmissionRecord(
        id: _nextSubmissionId++,
        number: number,
        versionId: targetVersionId,
        source: source,
        receivedAtUtcMs: nowUtcMs,
      ),
    );

    final info = copied['PersonInfo'] is Map
        ? Map<String, dynamic>.from(copied['PersonInfo'] as Map)
        : const <String, dynamic>{};
    final unit = (info['parentBranchName'] ?? person.unit).toString().trim();
    final dept = (info['lzBranchName'] ?? person.department).toString().trim();
    final job = (info['job'] ?? person.job).toString().trim();
    final rank = (info['rank'] ?? person.rank).toString().trim();
    final nextUnit = unit.isEmpty ? person.unit : unit;
    final nextDept = dept.isEmpty ? person.department : dept;
    final nextJob = job.isEmpty ? person.job : job;
    final nextRank = rank.isEmpty ? person.rank : rank;
    final mergedForProgress = mergeArchiveRecordWithPerson(
      body: copied,
      number: number,
      name: person.name,
      unit: nextUnit,
      department: nextDept,
      job: nextJob,
      rank: nextRank,
      rosterDetails: person.rosterDetails,
    );
    final progress = calculateProgress(mergedForProgress, _rules).percentage;

    final updated = person.copyWith(
      unit: nextUnit,
      department: nextDept,
      job: nextJob,
      rank: nextRank,
      currentVersionId: targetVersionId,
      progress: progress,
      rulesVersion: _rules.version,
      lastUpdatedUtcMs: nowUtcMs,
      lastSubmissionUtcMs: nowUtcMs,
    );
    final resolvedCode = _orgIndex.resolvePersonCode(
          updated,
          customMappings: _orgMappingMap,
        ) ??
        (person.orgCode != null &&
                (_orgRoot == null || _orgIndex.targets.containsKey(person.orgCode))
            ? person.orgCode
            : null);
    final finalPerson = updated.copyWith(
      orgCode: resolvedCode,
      clearOrgCode: resolvedCode == null,
    );
    _people[number] = finalPerson;
    return finalPerson;
  }

  @override
  Future<PersonRecord> restoreVersion(String number, int versionId) async {
    final person = _people[number];
    final list = _versions[number];
    if (person == null || list == null) {
      throw StateError('所选档案或版本不存在');
    }
    final target = list.where((v) => v.id == versionId).firstOrNull;
    if (target == null) {
      throw StateError('该版本不属于所选档案');
    }
    final merged = mergeArchiveRecordWithPerson(
      body: target.body,
      number: person.number,
      name: person.name,
      unit: person.unit,
      department: person.department,
      job: person.job,
      rank: person.rank,
      rosterDetails: person.rosterDetails,
    );
    final progress = calculateProgress(merged, _rules).percentage;
    final nowUtcMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    // 恢复历史版本不写入 SubmissionRecord，避免虚增本年度更新
    final updated = person.copyWith(
      currentVersionId: target.id,
      progress: progress,
      rulesVersion: _rules.version,
      lastUpdatedUtcMs: nowUtcMs,
    );
    _people[number] = updated;
    return updated;
  }

  @override
  Future<void> assignOrganization({
    required List<String> numbers,
    required String orgCode,
    required String unit,
    required String department,
  }) async {
    final nowUtcMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    for (final number in numbers.toSet()) {
      final person = _people[number];
      if (person == null) continue;
      final current = await getCurrentVersion(number);
      final nextProgress = current == null
          ? 0
          : calculateProgress(
              mergeArchiveRecordWithPerson(
                body: current.body,
                number: person.number,
                name: person.name,
                unit: unit,
                department: department,
                job: person.job,
                rank: person.rank,
                rosterDetails: person.rosterDetails,
              ),
              _rules,
            ).percentage;
      _people[number] = person.copyWith(
        unit: unit,
        department: department,
        orgCode: orgCode,
        assignedOrgCode: orgCode,
        progress: nextProgress,
        lastUpdatedUtcMs: nowUtcMs,
      );
    }
  }

  @override
  Future<void> deleteArchives(List<String> numbers) async {
    final targetSet = numbers.toSet();
    for (final n in targetSet) {
      _people.remove(n);
      _versions.remove(n);
    }
    _submissions.removeWhere((s) => targetSet.contains(s.number));
  }

  @override
  Future<void> recalculateAllProgress(RequiredRules rules) async {
    for (final entry in _people.entries.toList()) {
      final person = entry.value;
      if (!person.isArchived) {
        _people[entry.key] = person.copyWith(
          progress: 0,
          rulesVersion: rules.version,
        );
        continue;
      }
      final current = await getCurrentVersion(person.number);
      final pct = current == null
          ? 0
          : calculateProgress(
              mergeArchiveRecordWithPerson(
                body: current.body,
                number: person.number,
                name: person.name,
                unit: person.unit,
                department: person.department,
                job: person.job,
                rank: person.rank,
                rosterDetails: person.rosterDetails,
              ),
              rules,
            ).percentage;
      _people[entry.key] = person.copyWith(
        progress: pct,
        rulesVersion: rules.version,
      );
    }
  }

  @override
  Future<Map<String, dynamic>> loadDraft() async => _deepCopy(_draft);

  @override
  Future<void> saveDraft(Map<String, dynamic> draft) async {
    _draft = _deepCopy(draft);
  }

  @override
  Future<Map<String, dynamic>> exportConfigBundle() async {
    return {
      'bundleType': 'lianzheng_config',
      'exportedAtUtcMs': DateTime.now().toUtc().millisecondsSinceEpoch,
      'requiredRules': _rules.toJson(),
      'organization': _orgRoot?.toJson(),
      if (_orgMappings.isNotEmpty)
        'orgMappings': _orgMappings.values.map((m) => m.toJson()).toList(),
    };
  }

  @override
  Future<void> importConfigBundle(Map<String, dynamic> bundle) async {
    if (bundle['orgMappings'] is List) {
      final rawMap = <String, String>{};
      for (final item in (bundle['orgMappings'] as List).whereType<Map>()) {
        final m = OrgNameMapping.fromJson(Map<String, dynamic>.from(item));
        if (m.rawName.isNotEmpty && m.orgCode.isNotEmpty) {
          rawMap[m.rawName] = m.orgCode;
        }
      }
      if (rawMap.isNotEmpty) await saveOrgMappings(rawMap);
    }
    if (bundle['organization'] is Map) {
      await saveOrganization(
        OrgNode.fromJson(Map<String, dynamic>.from(bundle['organization'] as Map)),
      );
    }
    if (bundle['requiredRules'] is Map) {
      await saveRequiredRules(
        RequiredRules.fromJson(
          Map<String, dynamic>.from(bundle['requiredRules'] as Map),
        ),
      );
    }
  }

  final List<EventLogEntry> _events = [];
  int _nextEventId = 1;

  void _recordEvent(String action, String summary, String result) {
    _events.insert(
      0,
      EventLogEntry(
        id: _nextEventId++,
        timeUtcMs: DateTime.now().toUtc().millisecondsSinceEpoch,
        action: action,
        summary: summary,
        result: result,
      ),
    );
  }

  @override
  Future<List<ImportOutcome>> importRosterEntries(
    List<ParsedRosterEntry> entries,
    String sourceLabel,
  ) async {
    final outcomes = <ImportOutcome>[];
    final nowUtcMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    var okCount = 0;
    for (final entry in entries) {
      if (!entry.isValid) {
        outcomes.add(
          ImportOutcome(
            success: false,
            message: '第 ${entry.lineNumber} 行 · ${entry.error}',
          ),
        );
        continue;
      }
      final prev = _people[entry.number];
      if (prev != null &&
          normalizeNameKey(prev.name) != normalizeNameKey(entry.name)) {
        outcomes.add(
          ImportOutcome(
            success: false,
            message:
                '第 ${entry.lineNumber} 行 · 该身份证在档案库对应「${prev.name}」，本次导入为「${entry.name}」',
          ),
        );
        continue;
      }
      final unit = prev?.assignedOrgCode != null ? prev!.unit : entry.unit;
      final dept =
          prev?.assignedOrgCode != null ? prev!.department : entry.department;
      final matchedCode = prev?.assignedOrgCode ??
          _orgIndex.match(unit, dept, customMappings: _orgMappingMap) ??
          (prev?.orgCode != null &&
                  (_orgRoot == null || _orgIndex.targets.containsKey(prev!.orgCode))
              ? prev!.orgCode
              : null);
      final mergedDetails = {...(prev?.rosterDetails ?? const {}), ...entry.extraDetails};
      var nextProgress = prev?.progress ?? 0;
      if (prev?.currentVersionId != null) {
        final curVer = await getCurrentVersion(entry.number);
        if (curVer != null) {
          nextProgress = calculateProgress(
            mergeArchiveRecordWithPerson(
              body: curVer.body,
              number: entry.number,
              name: entry.name,
              unit: unit,
              department: dept,
              job: entry.job,
              rank: entry.rank,
              rosterDetails: mergedDetails,
            ),
            _rules,
          ).percentage;
        }
      }
      _people[entry.number] = PersonRecord(
        number: entry.number,
        name: entry.name,
        unit: unit,
        department: dept,
        job: entry.job,
        rank: entry.rank,
        currentVersionId: prev?.currentVersionId,
        orgCode: matchedCode,
        assignedOrgCode: prev?.assignedOrgCode,
        rosterDetails: mergedDetails,
        rosterRegistered: true,
        progress: nextProgress,
        rulesVersion: _rules.version,
        lastUpdatedUtcMs: nowUtcMs,
        lastSubmissionUtcMs: prev?.lastSubmissionUtcMs,
      );
      okCount++;
      outcomes.add(
        ImportOutcome(success: true, message: '第 ${entry.lineNumber} 行 · 已建档或更新'),
      );
    }
    _recordEvent(
      'import_roster',
      '来源 $sourceLabel：成功 $okCount / 共 ${entries.length} 条',
      okCount == entries.length ? 'success' : 'partial',
    );
    return outcomes;
  }

  @override
  Future<List<ImportOutcome>> importRecords(
    List<Map<String, dynamic>> records,
    String sourceLabel, {
    bool createMissing = true,
    DateTime? timestampUtc,
  }) async {
    final outcomes = <ImportOutcome>[];
    final nowUtcMs = (timestampUtc ?? DateTime.now().toUtc()).millisecondsSinceEpoch;
    var okCount = 0;
    for (var i = 0; i < records.length; i++) {
      final idx = i + 1;
      try {
        final rawInfo = records[i]['PersonInfo'];
        if (rawInfo is! Map) {
          throw const FormatException('缺少基本情况（PersonInfo）');
        }
        final info = canonicalizeSectionRow(
          'PersonInfo',
          Map<String, dynamic>.from(rawInfo),
        );
        final verified = validateIdentity(
          info['name']?.toString(),
          info['idCard']?.toString(),
        );
        final prev = _people[verified.number];
        if (prev != null &&
            normalizeNameKey(prev.name) != normalizeNameKey(verified.name)) {
          throw FormatException(
            '该身份证号码在档案库对应「${prev.name}」，本次导入姓名为「${verified.name}」',
          );
        }
        if (prev == null && !createMissing) {
          throw const FormatException('未找到匹配的名单档案，请先导入人员名单');
        }
        final isNewArchive = prev == null;
        final enriched = enrichRecordFromContext(records[i]);
        final enrichedInfo = canonicalizeSectionRow(
          'PersonInfo',
          Map<String, dynamic>.from(enriched['PersonInfo'] as Map),
        );
        final unit = (enrichedInfo['parentBranchName'] ?? '').toString().trim();
        final dept = (enrichedInfo['lzBranchName'] ?? '').toString().trim();
        final job = (enrichedInfo['job'] ?? '').toString().trim();
        final rank = (enrichedInfo['rank'] ?? '').toString().trim();
        if (prev == null) {
          _people[verified.number] = PersonRecord(
            number: verified.number,
            name: verified.name,
            unit: unit,
            department: dept,
            job: job,
            rank: rank,
            orgCode: _orgIndex.match(
              unit,
              dept,
              customMappings: _orgMappingMap,
            ),
            rosterRegistered: false,
            rulesVersion: _rules.version,
            lastUpdatedUtcMs: nowUtcMs,
          );
        }
        await saveArchiveVersion(
          number: verified.number,
          body: enriched,
          source: sourceLabel,
          timestampUtc: DateTime.fromMillisecondsSinceEpoch(nowUtcMs, isUtc: true),
        );
        okCount++;
        final label = isNewArchive
            ? (unit.isNotEmpty
                ? '已直接建档并归档（${verified.name} · $unit）'
                : '已直接建档并归档（${verified.name}）')
            : '已更新档案（${verified.name}）';
        outcomes.add(ImportOutcome(success: true, message: '第 $idx 条 · $label'));
      } on FormatException catch (err) {
        outcomes.add(ImportOutcome(success: false, message: '第 $idx 条 · ${err.message}'));
      }
    }
    _recordEvent(
      'import_records',
      '来源 $sourceLabel：成功 $okCount / 共 ${records.length} 条',
      okCount == records.length ? 'success' : 'partial',
    );
    return outcomes;
  }

  @override
  Future<KinshipGraph> buildKinshipGraph(String rootNumber, {int? edgeLimit}) async {
    final currentVersions = await getAllCurrentVersions();
    return buildKinshipNetwork(
      rootNumber: rootNumber,
      peopleByNumber: _people,
      currentVersionsByNumber: currentVersions,
      edgeLimit: edgeLimit,
    );
  }

  @override
  Future<Map<String, dynamic>> createBackupSnapshot() async {
    _recordEvent('backup_export', '导出内存演示库快照', 'success');
    return {
      'format': 'lianzheng_v2',
      'settings': [
        {'key': 'required_rules', 'value': jsonEncode(_rules.toJson())},
        if (_orgRoot != null) {'key': 'org', 'value': jsonEncode(_orgRoot!.toJson())},
        if (_orgMappings.isNotEmpty)
          {
            'key': 'org_name_mappings',
            'value': jsonEncode(_orgMappings.values.map((m) => m.toJson()).toList()),
          },
        {'key': 'draft', 'value': jsonEncode(_draft)},
      ],
      'person': _people.values
          .map(
            (p) => {
              'number': p.number,
              'name': p.name,
              'unit': p.unit,
              'department': p.department,
              'job': p.job,
              'rank': p.rank,
              'roster_details': jsonEncode(p.rosterDetails),
              'current_version_id': p.currentVersionId,
              'org_code': p.orgCode,
              'assigned_org_code': p.assignedOrgCode,
              'roster_registered': p.rosterRegistered ? 1 : 0,
              'progress': p.progress,
              'rules_version': p.rulesVersion,
              'last_updated_utc_ms': p.lastUpdatedUtcMs,
              'last_submission_utc_ms': p.lastSubmissionUtcMs,
            },
          )
          .toList(),
      'version': [
        for (final list in _versions.values)
          for (final v in list)
            {
              'id': v.id,
              'number': v.number,
              'digest': v.digest,
              'body': jsonEncode(v.body),
              'source': v.source,
              'received_at_utc_ms': v.receivedAtUtcMs,
            },
      ],
      'submission': _submissions
          .map(
            (s) => {
              'id': s.id,
              'number': s.number,
              'version_id': s.versionId,
              'source': s.source,
              'received_at_utc_ms': s.receivedAtUtcMs,
            },
          )
          .toList(),
      'relation': const <Map<String, dynamic>>[],
      'event_log': const <Map<String, dynamic>>[],
    };
  }

  @override
  Future<void> restoreBackupSnapshot(Map<String, dynamic> snapshot) async {
    _recordEvent('backup_restore', '演示模式恢复整库快照', 'success');
  }

  @override
  Future<int> migrateLegacySqliteFile(String legacyDbPath) async {
    throw UnsupportedError('Web 预览环境不支持读取本地 SQLite 文件，请在 Windows 或 Android 原生端执行迁移');
  }

  @override
  Future<List<EventLogEntry>> listEventLogs({int limit = 200}) async {
    return _events.take(limit).toList();
  }

  @override
  Future<void> close() async {}
}
