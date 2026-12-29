import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { test } from 'node:test';

const source = path => readFile(new URL(`../entry/src/main/ets/${path}`, import.meta.url), 'utf8');

test('智慧树平台已接入后台导入而不是官网占位', async () => {
  const model = await source('model/HomeworkModels.ets');
  const syncer = await source('service/HomeworkSyncer.ets');
  const login = await source('pages/homework/HomeworkLoginPage.ets');
  assert.match(model, /id: PLATFORM_ZHIHUISHU,[\s\S]*?subtitle: '支持课程作业与考试同步',[\s\S]*?supported: true/);
  assert.match(syncer, /import \{ ZhihuishuImporter \} from '\.\/homework\/ZhihuishuImporter';/);
  assert.match(syncer, /platformId === PLATFORM_ZHIHUISHU[\s\S]*?ZhihuishuImporter\.importAll/);
  assert.doesNotMatch(model, /id: PLATFORM_ZHIHUISHU,[\s\S]*?websiteOnly: true/);
  assert.match(login, /this\.platformId === 'zhihuishu' \? 'zhihuishu\.com'/);
});

test('智慧树导入器覆盖密钥交换、两类课程和作业考试分页', async () => {
  const code = await source('service/homework/ZhihuishuImporter.ets');
  for (const url of [
    'appcomm-user.zhihuishu.com/app-commserv-user/c/has',
    'studentexam-api.zhihuishu.com/studentExam/gateway/t/v1/student/getStudentHomework',
    'taurusexam-api.zhihuishu.com/taurusExam/gateway/t/v1/student/getStudentFinalExam',
    'hike-teaching-api.zhihuishu.com/gateway/t/v1/student/online/course/getCourseList',
    'hiexam-server.zhihuishu.com/zhsathome/homeworkUser/List',
    'hike-examstu.zhihuishu.com/zhsathome/examStu/List',
  ]) assert.ok(code.includes(url), `缺少智慧树接口 ${url}`);
  assert.match(code, /rsaPkcs1Encrypt\(publicKey/);
  assert.match(code, /rsaPkcs1PublicDecrypt\(publicKey/);
  assert.match(code, /aesCbcEncrypt\(/);
  assert.match(code, /aesEcbEncrypt\(/);
  assert.match(code, /for \(let flag = 1; flag <= 2; flag\+\+\)/);
  assert.match(code, /studentHomeworkList/);
  assert.match(code, /fetchFlippedList/);
});

test('智慧树 RSA 响应使用公钥模幂，避免调用只接受私钥的 Harmony 解密模式', async () => {
  const crypto = await source('service/homework/ZhihuishuCrypto.ets');
  assert.match(crypto, /function modPow\(base: bigint, exponent: bigint, modulus: bigint\)/);
  assert.match(crypto, /decodeRsaPublicNumbers\(publicKeyDer\)/);
  assert.match(crypto, /modPow\(bytesToBigInt\(cipherText\), key\.exponent, key\.modulus\)/);
  assert.doesNotMatch(crypto, /rsaPkcs1PublicDecrypt[\s\S]*?CryptoMode\.DECRYPT_MODE/);
});

test('业务后端备用节点全部使用 HTTPS', async () => {
  const files = [
    'net/HttpRequest.ts', 'net/ApiService.ts', 'net/CampusNewsApi.ets',
    'net/CultivationPlanApi.ets', 'net/TrainingPlanApi.ets',
  ];
  for (const file of files) {
    const code = await source(file);
    assert.doesNotMatch(code, /http:\/\/port\.happylandmc\.cc:52144/, `${file} 仍包含明文备用节点`);
  }
  const http = await source('net/HttpRequest.ts');
  assert.match(http, /'https:\/\/www\.lyzyy\.love'/);
  assert.match(http, /secureRequest/);
});
