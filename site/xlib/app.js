(() => {
  const GITHUB_REPO = 'KingPenguinMan/xlib-android';
  const GITHUB_URL = `https://github.com/${GITHUB_REPO}`;

  const FALLBACK_RELEASES = [
    {
      tag_name: 'v0.3.4',
      name: 'xlib 0.3.4',
      created_at: '2027-01-02T17:20:00+08:00',
      body: [
        '- **搜索页下载横幅与任务切换**：搜索结果页底部恢复「下载中…」实时进度条与悬浮球，新增「搜索结果 / 下载任务」双栏切换，输入法弹起时自动隐藏不遮挡。',
        '- **三大金刚导航栏全面适配**：修复传统三键系统导航栏下底栏、悬浮下载条、更新进度条及各类弹窗底部的遮挡问题，并统一导航栏底色与图标对比度。',
        '- **微信读书支持按需开关**：在「设置 → 微信读书」新增总开关及底栏、搜索页独立开关，关闭后立即生效并持久保存。',
        '- **历史下载记录加载不全修复**：补全多格式分页解析与单页条数上限，修复同名不同作者书籍被误去重，支持自动续加载与一键「加载全部」。'
      ].join('\n'),
      assets: [
        { name: 'xlib-android-v0.3.4-arm64-v8a.apk', browser_download_url: 'https://github.com/KingPenguinMan/xlib-android/releases/download/v0.3.4/xlib-android-v0.3.4-arm64-v8a.apk' },
        { name: 'xlib-android-v0.3.4-armeabi-v7a.apk', browser_download_url: 'https://github.com/KingPenguinMan/xlib-android/releases/download/v0.3.4/xlib-android-v0.3.4-armeabi-v7a.apk' },
        { name: 'xlib-android-v0.3.4-x86_64.apk', browser_download_url: 'https://github.com/KingPenguinMan/xlib-android/releases/download/v0.3.4/xlib-android-v0.3.4-x86_64.apk' },
        { name: 'xlib-kindle-v0.3.4-arm64-v8a.apk', browser_download_url: 'https://github.com/KingPenguinMan/xlib-android/releases/download/v0.3.4/xlib-kindle-v0.3.4-arm64-v8a.apk' },
        { name: 'xlib-kindle-v0.3.4-armeabi-v7a.apk', browser_download_url: 'https://github.com/KingPenguinMan/xlib-android/releases/download/v0.3.4/xlib-kindle-v0.3.4-armeabi-v7a.apk' },
        { name: 'xlib-kindle-v0.3.4-x86_64.apk', browser_download_url: 'https://github.com/KingPenguinMan/xlib-android/releases/download/v0.3.4/xlib-kindle-v0.3.4-x86_64.apk' },
        { name: 'SHA256SUMS.txt', browser_download_url: 'https://github.com/KingPenguinMan/xlib-android/releases/download/v0.3.4/SHA256SUMS.txt' }
      ]
    },
    {
      tag_name: 'v0.3.3',
      name: 'xlib 0.3.3',
      created_at: '2026-12-28T01:55:00+08:00',
      body: [
        '- **切页更丝滑**：彻底优化了底部切换、主题渲染与液态玻璃动效，消除切页掉帧，二级页面支持左边缘右滑返回。',
        '- **线路更稳、直连更快**：新增多源云端动态线路与自动并发探测，遇到拦截或超时无感切线；检查更新与热补丁接入国内多路高速镜像。',
        '- **断点续传与防重下载**：图书下载支持暂停、继续与断点续传，已下载图书直接打开避免重复耗额度；应用内更新支持断点续传与 SHA-256 校验。',
        '- **在线试读与未登录畅逛**：修复在线试读问题；未登录也能顺畅搜书、看详情、逛作者页和试读；注册页内置打开且完成后自动登录。',
        '- **云端收藏同步 & 首页秒开**：我的收藏双向云端同步；首页书单与封面图本地缓存冷启动秒开；全新独立「设置」页分类清晰。'
      ].join('\n'),
      assets: [
        { name: 'xlib-android-v0.3.3-arm64-v8a.apk', browser_download_url: 'https://github.com/KingPenguinMan/xlib-android/releases/download/v0.3.3/xlib-android-v0.3.3-arm64-v8a.apk' },
        { name: 'xlib-android-v0.3.3-armeabi-v7a.apk', browser_download_url: 'https://github.com/KingPenguinMan/xlib-android/releases/download/v0.3.3/xlib-android-v0.3.3-armeabi-v7a.apk' },
        { name: 'xlib-android-v0.3.3-x86_64.apk', browser_download_url: 'https://github.com/KingPenguinMan/xlib-android/releases/download/v0.3.3/xlib-android-v0.3.3-x86_64.apk' },
        { name: 'xlib-kindle-v0.3.3-arm64-v8a.apk', browser_download_url: 'https://github.com/KingPenguinMan/xlib-android/releases/download/v0.3.3/xlib-kindle-v0.3.3-arm64-v8a.apk' },
        { name: 'xlib-kindle-v0.3.3-armeabi-v7a.apk', browser_download_url: 'https://github.com/KingPenguinMan/xlib-android/releases/download/v0.3.3/xlib-kindle-v0.3.3-armeabi-v7a.apk' },
        { name: 'xlib-kindle-v0.3.3-x86_64.apk', browser_download_url: 'https://github.com/KingPenguinMan/xlib-android/releases/download/v0.3.3/xlib-kindle-v0.3.3-x86_64.apk' },
        { name: 'SHA256SUMS.txt', browser_download_url: 'https://github.com/KingPenguinMan/xlib-android/releases/download/v0.3.3/SHA256SUMS.txt' }
      ]
    },
    {
      tag_name: 'v0.3.2',
      name: 'xlib 0.3.2',
      created_at: '2026-12-20T20:45:00+08:00',
      body: [
        '- **字体自定义**：内置多款字体，支持导入 TTF / OTF / TTC，字号、宽度、粗细可微调。',
        '- **主题风格升级**：新增多种主题风格，液态玻璃背景可换色。',
        '- **热补丁机制**：部分线路与配色优化无需重新安装新版本即可生效。'
      ].join('\n'),
      assets: []
    },
    {
      tag_name: 'v0.3.1',
      name: 'xlib 0.3.1',
      created_at: '2026-11-29T17:36:00+08:00',
      body: [
        '- **格式筛选与加载更多**：支持按 EPUB、PDF、MOBI、AZW3 等格式精准找书。',
        '- **全局下载进度条**：搜索页和首页各栏目实时展示下载进度，可折叠成悬浮球。',
        '- **自定义线路同步**：支持将自定义线路备份到账号或通过迁移码导入。'
      ].join('\n'),
      assets: []
    }
  ];

  let releases = FALLBACK_RELEASES;
  let selectedEdition = 'android'; // 'android' | 'kindle'

  const $ = (id) => document.getElementById(id);

  function latestRelease() {
    return releases.find((r) => !r.draft && !r.prerelease) || releases[0];
  }

  function findAsset(release, edition, abi) {
    const assets = Array.isArray(release.assets) ? release.assets : [];
    const wantKindle = edition === 'kindle';
    return assets.find((a) => {
      const name = String(a.name || '');
      return name.endsWith(`-${abi}.apk`) && name.includes('-kindle-') === wantKindle;
    });
  }

  function findSums(release) {
    const assets = Array.isArray(release.assets) ? release.assets : [];
    return assets.find((a) => String(a.name || '').toLowerCase() === 'sha256sums.txt');
  }

  function resolveDownloadUrl(release, edition, abi) {
    const tag = release.tag_name || 'v0.3.3';
    const prefix = edition === 'kindle' ? 'xlib-kindle' : 'xlib-android';
    const fallbackName = `${prefix}-${tag}-${abi}.apk`;
    const asset = findAsset(release, edition, abi);
    return {
      url: asset ? asset.browser_download_url : `${GITHUB_URL}/releases/download/${tag}/${fallbackName}`,
      name: asset ? asset.name : fallbackName
    };
  }

  function renderDownloadPanel() {
    const rel = latestRelease();
    const ver = (rel.tag_name || 'v0.3.3').replace(/^v/, '');
    const navVer = $('nav-version');
    if (navVer) navVer.textContent = `v${ver}`;

    const primary = resolveDownloadUrl(rel, selectedEdition, 'arm64-v8a');
    const cta = $('primary-download-btn');
    const ctaText = $('primary-download-label');
    const fileLabel = $('primary-filename');

    if (cta) cta.href = primary.url;
    if (ctaText) {
      const editionText = selectedEdition === 'kindle' ? '墨水屏版' : '手机正式版';
      ctaText.textContent = `GitHub 直接下载 v${ver} · ${editionText}`;
    }
    if (fileLabel) {
      fileLabel.textContent = primary.name;
    }

    const abiList = $('abi-list');
    if (abiList) {
      const rows = [
        { abi: 'arm64-v8a', label: '64 位手机（绝大多数现代安卓机）' },
        { abi: 'armeabi-v7a', label: '32 位设备（较早机型 / 部分老电纸书）' },
        { abi: 'x86_64', label: '电脑模拟器（雷电 / MuMu / BlueStacks）' }
      ];
      abiList.innerHTML = '';
      for (const row of rows) {
        const info = resolveDownloadUrl(rel, selectedEdition, row.abi);
        const item = document.createElement('div');
        item.className = 'abi-item';
        const left = document.createElement('span');
        left.textContent = row.label;
        const link = document.createElement('a');
        link.href = info.url;
        link.target = '_blank';
        link.rel = 'noopener noreferrer';
        link.textContent = row.abi;
        item.append(left, link);
        abiList.appendChild(item);
      }
      const sums = findSums(rel);
      if (sums) {
        const item = document.createElement('div');
        item.className = 'abi-item';
        const left = document.createElement('span');
        left.textContent = '安装包完整性校验文件';
        const link = document.createElement('a');
        link.href = sums.browser_download_url;
        link.target = '_blank';
        link.rel = 'noopener noreferrer';
        link.textContent = 'SHA256SUMS.txt';
        item.append(left, link);
        abiList.appendChild(item);
      }
    }
  }

  function escapeHtml(text) {
    return String(text || '')
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;');
  }

  function parseBullets(markdown) {
    let clean = String(markdown || '');
    for (const marker of ['## 下载', '## 支持']) {
      const idx = clean.indexOf(marker);
      if (idx >= 0) clean = clean.slice(0, idx);
    }
    const lines = clean.split('\n').map((l) => l.trim()).filter(Boolean);
    const items = [];
    for (const line of lines) {
      if (line.startsWith('#')) continue;
      if (line.startsWith('- ') || line.startsWith('• ')) {
        items.push(line.replace(/^[-•]\s+/, ''));
      }
    }
    return items.slice(0, 6);
  }

  function formatInline(text) {
    return escapeHtml(text)
      .replace(/\[([^\]]+)\]\((https?:\/\/[^)]+)\)/g, '<a href="$2" target="_blank" rel="noopener noreferrer" style="color:var(--sage);text-decoration:underline">$1</a>')
      .replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>')
      .replace(/`([^`]+)`/g, '<code>$1</code>');
  }

  function renderChangelog() {
    const list = $('changelog-list');
    if (!list) return;
    list.innerHTML = '';
    const visible = releases.filter((r) => !r.draft && !r.prerelease).slice(0, 4);
    visible.forEach((rel, idx) => {
      const card = document.createElement('article');
      card.className = idx === 0 ? 'release-card latest' : 'release-card';
      const date = escapeHtml(String(rel.created_at || '').slice(0, 10));
      const bullets = parseBullets(rel.body);
      const titleText = escapeHtml(rel.name || rel.tag_name);
      card.innerHTML = `
        <div class="release-head">
          <div class="release-title">
            <span>${titleText}</span>
            ${idx === 0 ? '<span class="release-badge">最新正式版</span>' : ''}
          </div>
          ${date ? `<span class="release-date">${date}</span>` : ''}
        </div>
        <ul class="release-notes">
          ${bullets.map((b) => `<li>${formatInline(b)}</li>`).join('')}
        </ul>
      `;
      list.appendChild(card);
    });
  }

  async function syncLiveReleases() {
    const sources = [
      `https://fastly.jsdelivr.net/gh/${GITHUB_REPO}@main/releases.json`,
      `https://raw.githubusercontent.com/${GITHUB_REPO}/main/releases.json`
    ];
    for (const url of sources) {
      try {
        const res = await fetch(url, { cache: 'no-cache' });
        if (!res.ok) continue;
        const data = await res.json();
        if (Array.isArray(data) && data.length > 0 && data[0].tag_name) {
          releases = data;
          renderDownloadPanel();
          renderChangelog();
          return;
        }
      } catch (_) {}
    }
  }

  async function syncGithubStars() {
    try {
      const res = await fetch(`https://api.github.com/repos/${GITHUB_REPO}`);
      if (!res.ok) return;
      const info = await res.json();
      if (typeof info.stargazers_count === 'number') {
        const badge = $('github-star-count');
        if (badge) {
          badge.textContent = String(info.stargazers_count);
          badge.hidden = false;
        }
      }
    } catch (_) {}
  }

  function initTheme() {
    const saved = localStorage.getItem('xlib-site-theme');
    const prefersDark = window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches;
    const initial = saved || (prefersDark ? 'dark' : 'light');
    document.documentElement.setAttribute('data-theme', initial);
    const btn = $('theme-toggle-btn');
    if (btn) {
      btn.addEventListener('click', () => {
        const cur = document.documentElement.getAttribute('data-theme') === 'dark' ? 'dark' : 'light';
        const next = cur === 'dark' ? 'light' : 'dark';
        document.documentElement.setAttribute('data-theme', next);
        localStorage.setItem('xlib-site-theme', next);
      });
    }
  }

  function initControls() {
    document.querySelectorAll('[data-edition]').forEach((btn) => {
      btn.addEventListener('click', () => {
        selectedEdition = btn.dataset.edition;
        document.querySelectorAll('[data-edition]').forEach((b) =>
          b.classList.toggle('active', b === btn)
        );
        // 同步切换右侧手机演示风格：点墨水屏版时自动展示墨水屏效果
        if (selectedEdition === 'kindle') {
          setPhoneMode('eink');
        } else if ($('phone-screen')?.classList.contains('mode-eink')) {
          setPhoneMode('classic');
        }
        renderDownloadPanel();
      });
    });

    const moreBtn = $('more-abis-toggle');
    const moreBox = $('more-abis');
    if (moreBtn && moreBox) {
      moreBtn.addEventListener('click', () => {
        const open = moreBox.classList.toggle('open');
        moreBtn.setAttribute('aria-expanded', String(open));
        moreBtn.textContent = open ? '收起其他架构' : '其他架构 / 校验和 ▾';
      });
    }

    document.querySelectorAll('[data-phone-mode]').forEach((btn) => {
      btn.addEventListener('click', () => setPhoneMode(btn.dataset.phoneMode));
    });
  }

  function setPhoneMode(mode) {
    const screen = $('phone-screen');
    if (!screen) return;
    screen.classList.remove('mode-classic', 'mode-glass', 'mode-eink');
    screen.classList.add(`mode-${mode}`);
    document.querySelectorAll('[data-phone-mode]').forEach((b) =>
      b.classList.toggle('active', b.dataset.phoneMode === mode)
    );
  }

  initTheme();
  initControls();
  renderDownloadPanel();
  renderChangelog();
  syncLiveReleases();
  syncGithubStars();
})();
