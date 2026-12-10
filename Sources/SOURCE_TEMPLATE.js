/*!
 * @name 示例音源（模板）
 * @description 洛雪自定义音源模板：演示 lx.on('request') 的写法，填好平台逻辑后即可导入
 * @version v1.0.0
 * @author LxWatch
 * @homepage https://www.lxmusic.cn
 * @preserve
 */
'use strict'

// 声明本音源覆盖的平台与音质。
// 平台代号：kw 酷我、kg 酷狗、tx QQ音乐、wy 网易云、mg 咪咕。
// actions 里写本音源能做的事：musicUrl（必须）、lyric、pic（可选）。
// qualitys 写支持的音质档位。
lx.send('inited', {
  sources: {
    wy: {
      type: 'music',
      actions: ['musicUrl'],
      qualitys: ['128k', '320k', 'flac'],
    },
  },
})

// 宿主请求入口：每次要点播 / 取歌词 / 取封面时调用。
// 参数：{ source, action, info }，其中 info = { type, musicInfo }，
// musicInfo 是宿主搜索得到的歌曲信息，含 name / singer / albumName / id，
// 以及平台特有的字段，如网易的 id、QQ 的 songmid、酷狗的 hash、酷我的 rid。
lx.on('request', async ({ source, action, info }) => {
  const { musicInfo } = info

  switch (action) {
    case 'musicUrl': {
      // TODO: 在这里按 musicInfo（如 musicInfo.id / songmid / hash）
      // 调用平台接口取播放链接，返回 http(s) 开头的字符串。
      // 下面是 lx.request 的用法示例：GET 请求，回调里拿 resp.body 解析。
      //
      // const url = `https://example.com/song/url?id=${musicInfo.id}`
      // const { body } = await new Promise((resolve, reject) => {
      //   lx.request(url, { method: 'get', timeout: 10000 }, (err, resp, body) => {
      //     if (err) return reject(err)
      //     if (resp.statusCode !== 200) return reject(new Error('http ' + resp.statusCode))
      //     resolve({ body })
      //   })
      // })
      // const data = JSON.parse(body)
      // return data.url // 必须是 https:// 或 http:// 开头的播放地址
      //
      // 常用工具：
      // - lx.utils.crypto.md5(str)          MD5（十六进制小写）
      // - lx.utils.crypto.aesEncrypt(buf, 'aes-128-cbc' | 'aes-128-ecb', key, iv)
      // - lx.utils.crypto.rsaEncrypt(buf, pemPublicKey)  RSA NoPadding
      // - lx.utils.buffer.from(str, 'base64' | 'hex' | 'utf8')
      // - lx.utils.buffer.bufToString(buf, 'base64' | 'hex' | 'utf8')
      // - lx.request(url, { method, headers, body, form, formData, timeout }, callback)
      throw new Error('示例模板未实现具体平台逻辑')
    }
    case 'lyric': {
      // 返回 { lyric, tlyric?, rlyric? }，lyric 为 LRC 文本。
      throw new Error('本音源不支持歌词')
    }
    case 'pic': {
      // 返回封面图片的 http(s) 地址字符串。
      throw new Error('本音源不支持封面')
    }
    default:
      throw new Error('未知 action：' + action)
  }
})
