/**
 * Săn Giá PC — Cloudflare Worker + Web App iPhone (PWA)
 * Không phụ thuộc thư viện ngoài (Zero-dependency ES Module).
 * Chạy trên Cloudflare Workers gói Free + KV Namespace tên: DEAL_KV
 *
 * Cấu trúc file:
 *  1. Hằng số & danh sách săn mặc định (5 món linh kiện PC)
 *  2. Chuẩn hóa chữ tiếng Việt, đọc giá VN & giải mã HTML
 *  3. Bộ tách dữ liệu (Parser) cho 6 nguồn: Chợ Tốt, Phong Vũ, GearVN, Tân Doanh, KCCShop, VOZ F68
 *  4. Bộ lọc khớp sản phẩm & chọn deal gửi Telegram
 *  5. Tầng gọi mạng (có timeout) & gửi Telegram
 *  6. Lưu trữ KV, kiểm tra đầu vào, bảo mật mã PIN & chạy lịch quét (Cron)
 *  7. Giao diện Web App tối ưu cho iPhone (PWA)
 *  8. Cổng API & trình xử lý chính (fetch + scheduled)
 */

// ============================================================================
// 1. HẰNG SỐ & DỮ LIỆU MẶC ĐỊNH
// ============================================================================

const KV_KEYS = {
  CONFIG: 'state:config',
  RESULTS: 'state:results',
  META: 'state:meta',
};

const FETCH_UA =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

const DEFAULT_WATCHLIST = [
  {
    id: 'ssd-1tb-nvme',
    name: 'SSD 1TB NVMe',
    query: 'ssd 1tb nvme',
    extraQueries: [],
    includeKeywords: ['ssd', '1tb'],
    anyKeywords: ['nvme', 'm.2', 'm2', 'pcie', 'gen4', 'gen 4', 'gen3'],
    excludeKeywords: [
      'box', 'vỏ', 'caddy', 'di động', 'gắn ngoài', 'portable', 'external',
      'sata', '2.5', 'pc gaming', 'bộ pc', 'laptop', 'macbook', 'tản nhiệt',
      'heatsink', 'adapter',
    ],
    minPrice: 700000,
    maxPrice: 3500000,
    targetPrice: 1500000,
    alertCondition: 'new',
    enabled: true,
    alertAllNew2nd: false,
  },
  {
    id: 'vga-9060xt-16gb-2fan',
    name: 'VGA RX 9060 XT 16GB (2 quạt)',
    query: 'rx 9060 xt 16gb',
    extraQueries: [],
    includeKeywords: ['9060', 'xt'],
    anyKeywords: ['16gb', '16g'],
    excludeKeywords: [
      '8gb', '8g', '3 fan', '3 quạt', 'triple', 'pc gaming', 'bộ pc',
      'trọn bộ', 'máy tính', 'combo', 'gaming oc', 'tuf gaming', 'nitro+',
      'hellhound', 'steel legend',
    ],
    minPrice: 6000000,
    maxPrice: 18000000,
    targetPrice: 11000000,
    alertCondition: '2nd',
    enabled: true,
    alertAllNew2nd: false,
  },
  {
    id: 'vga-9070-gre',
    name: 'VGA RX 9070 GRE',
    query: 'rx 9070 gre',
    extraQueries: [],
    includeKeywords: ['9070', 'gre'],
    anyKeywords: [],
    excludeKeywords: ['pc gaming', 'bộ pc', 'trọn bộ', 'máy tính', 'combo'],
    minPrice: 8000000,
    maxPrice: 22000000,
    targetPrice: 15000000,
    alertCondition: '2nd',
    enabled: true,
    alertAllNew2nd: false,
  },
  {
    id: 'cpu-5700x3d-5600x3d',
    name: 'CPU Ryzen 7 5700X3D',
    query: '5700x3d',
    extraQueries: [],
    includeKeywords: ['5700x3d'],
    anyKeywords: [],
    excludeKeywords: [
      'pc gaming', 'bộ pc', 'trọn bộ', 'máy tính', 'combo', 'vỏ hộp',
      'tản nhiệt', 'fan',
    ],
    minPrice: 2500000,
    maxPrice: 8500000,
    targetPrice: 4800000,
    alertCondition: '2nd',
    enabled: true,
    alertAllNew2nd: false,
  },
  {
    id: 'main-b550',
    name: 'Mainboard B550 (Wifi / thường)',
    query: 'mainboard b550',
    extraQueries: ['b550m'],
    includeKeywords: ['b550'],
    anyKeywords: [],
    excludeKeywords: [
      'pc gaming', 'bộ pc', 'trọn bộ', 'máy tính', 'combo', 'chặn main',
      'fe main', 'backplate', 'tấm chắn', 'cáp', 'xác', 'hư', 'lỗi',
    ],
    minPrice: 800000,
    maxPrice: 5500000,
    targetPrice: 1400000,
    alertCondition: 'new',
    enabled: true,
    alertAllNew2nd: false,
  },
];

const DEFAULT_SETTINGS = {
  telegramBotToken: '',
  telegramChatId: '',
  telegramEnabled: false,
  minDropPercent: 5,
  chototRegion: '',
  appPin: '',
};

const GLOBAL_JUNK_KEYWORDS = [
  'combo', 'trọn bộ', 'full bộ', 'bộ pc', 'pc gaming', 'thùng máy',
  'case máy', 'thanh lý case', 'thu mua', 'tìm mua', 'cần mua',
  'mua xác', 'cho thuê',
];

const VOZ_BUY_THREAD_RX =
  /^\s*(\[[^\]]*\]\s*)?(tìm mua|cần mua|mua\b|thu mua|tìm kèo|giao lưu|trade\b|wtt\b|wtb\b|nội quy|nhờ tư vấn|hỏi\b)|cần tìm mua|cần tìm combo|cần trade\b/i;

// ============================================================================
// 2. CHUẨN HÓA CHỮ, GIẢI MÃ HTML & ĐỌC GIÁ VIỆT NAM
// ============================================================================

const HTML_ENTITIES = {
  amp: '&',
  lt: '<',
  gt: '>',
  quot: '"',
  apos: "'",
  nbsp: ' ',
  ndash: '–',
  mdash: '—',
  rsquo: "'",
  lsquo: "'",
  rdquo: '"',
  ldquo: '"',
};

function decodeHtmlEntities(str) {
  if (!str) return '';
  return String(str)
    .replace(/&#x([0-9a-fA-F]+);/g, (_, hex) => {
      const cp = parseInt(hex, 16);
      return Number.isFinite(cp) ? String.fromCodePoint(cp) : '';
    })
    .replace(/&#(\d+);/g, (_, dec) => {
      const cp = parseInt(dec, 10);
      return Number.isFinite(cp) ? String.fromCodePoint(cp) : '';
    })
    .replace(/&([a-zA-Z]+);/g, (m, name) => HTML_ENTITIES[name.toLowerCase()] ?? m);
}

function decodeHtmlText(str) {
  if (!str) return '';
  const noTags = String(str).replace(/<[^>]+>/g, ' ');
  return decodeHtmlEntities(noTags).replace(/\s+/g, ' ').trim();
}

function escapeHtml(str) {
  return String(str ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;');
}

/**
 * Chuẩn hóa chữ tiếng Việt để so khớp từ khóa không bị lọt:
 * - Bỏ dấu tiếng Việt, đổi đ -> d, chữ thường
 * - Tách ranh giới chữ/số ("B550M" -> "b 550 m", "9060XT" -> "9060 xt")
 * - Bọc khoảng trắng 2 đầu để so khớp nguyên cụm từ
 */
function normalizeText(str) {
  if (!str) return ' ';
  const s = String(str)
    .toLowerCase()
    .replace(/đ/g, 'd')
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/(?<=\d)(?=[a-z])|(?<=[a-z])(?=\d)/g, ' ')
    .replace(/[^a-z0-9]+/g, ' ')
    .trim();
  return s ? ` ${s} ` : ' ';
}

function hasKeyword(normTitle, keyword) {
  const k = normalizeText(keyword);
  if (k === ' ') return true;
  return normTitle.includes(k);
}

function parseVndNumber(text) {
  if (!text) return 0;
  const matches = String(text).match(/\b\d{1,3}(?:[.,]\d{3}){1,3}\b|\b\d{5,9}\b/g);
  if (!matches || matches.length === 0) return 0;
  const digits = matches[matches.length - 1].replace(/[^\d]/g, '');
  const val = parseInt(digits, 10);
  return Number.isFinite(val) ? val : 0;
}

/**
 * Đọc giá tiếng Việt kiểu rao vặt VOZ / người dùng nhập:
 * Hỗ trợ: 4tr6, 4tr55, 4tr500, 4.8tr, 11tr, 1m4, 1800k, 1.400k, 4.800.000, 4800000đ
 * Tự loại số điện thoại và ngày tháng (05/29, 08/2026) để không nhận nhầm.
 */
function parseVozPrice(text) {
  if (!text) return 0;
  const clean = String(text)
    .replace(/\b0\d{8,10}\b/g, ' ')
    .replace(/\b\d{1,2}\/\d{2,4}\b/g, ' ');

  // 1) Dạng số thập phân triệu: 4.8tr, 4,5m, 1.5 triệu, 11.5 củ
  const decRx = /(?:^|[\s:(\-+~])(\d{1,2})[.,](\d{1,2})\s*(?:tr|triệu|trieu|m|củ|cu)(?=$|[\s,.)/!+\-đ₫])/gi;
  const decMatches = [...clean.matchAll(decRx)];
  if (decMatches.length > 0) {
    const last = decMatches[decMatches.length - 1];
    const num = parseFloat(`${last[1]}.${last[2]}`);
    if (Number.isFinite(num)) return Math.round(num * 1000000);
  }

  // 2) Dạng triệu + số lẻ phía sau: 4tr5, 4tr55, 4tr500, 11tr, 4m8, 1m4
  const trRx = /(?:^|[\s:(\-+~])(\d{1,2})\s*(?:tr|triệu|trieu|m|củ|cu)(?:\s*(\d{1,3}))?(?=$|[\s,.)/!+\-đ₫])/gi;
  const trMatches = [...clean.matchAll(trRx)];
  if (trMatches.length > 0) {
    const last = trMatches[trMatches.length - 1];
    let val = parseInt(last[1], 10) * 1000000;
    const minor = last[2] || '';
    if (minor.length === 1) val += parseInt(minor, 10) * 100000;
    else if (minor.length === 2) val += parseInt(minor, 10) * 10000;
    else if (minor.length === 3) val += parseInt(minor, 10) * 1000;
    return val;
  }

  // 3) Dạng nghìn có chữ k: 1800k, 1.400k, 4,800k (tránh bus 3k2 vì có số sau k)
  const kRx = /(?:^|[\s:(\-+~])(\d{1,2}[.,]\d{3}|\d{3,5})\s*k(?=$|[\s,.)/!+\-đ₫])/gi;
  const kMatches = [...clean.matchAll(kRx)];
  if (kMatches.length > 0) {
    const last = kMatches[kMatches.length - 1];
    const digits = last[1].replace(/[^\d]/g, '');
    const val = parseInt(digits, 10);
    if (Number.isFinite(val)) return val * 1000;
  }

  // 4) Dạng đủ dấu chấm/phẩy: 4.800.000 hoặc 11,000,000
  const fullRx = /(?:^|[\s:(\-+~])(\d{1,2}(?:[.,]\d{3}){2})(?=$|[\s,.)/!+\-đ₫vn])/gi;
  const fullMatches = [...clean.matchAll(fullRx)];
  if (fullMatches.length > 0) {
    const last = fullMatches[fullMatches.length - 1];
    const val = parseInt(last[1].replace(/[^\d]/g, ''), 10);
    if (Number.isFinite(val)) return val;
  }

  // 5) Dạng số liền kèm đ/vnd: 4800000đ
  const rawRx = /(?:^|[\s:(\-+~])([1-9]\d{5,7})\s*(?:đ|₫|vnđ|vnd)(?=$|[\s,.)/!+\-])/gi;
  const rawMatches = [...clean.matchAll(rawRx)];
  if (rawMatches.length > 0) {
    const last = rawMatches[rawMatches.length - 1];
    const val = parseInt(last[1], 10);
    if (Number.isFinite(val)) return val;
  }

  return 0;
}

function parseUserPrice(input) {
  if (typeof input === 'number' && Number.isFinite(input)) return Math.max(0, Math.round(input));
  const raw = String(input ?? '').trim();
  if (!raw) return 0;
  const compact = raw.replace(/\s+/g, '');
  if (/^\d+$/.test(compact)) return parseInt(compact, 10);
  if (/^\d{1,3}([.,]\d{3})+$/.test(compact)) return parseInt(compact.replace(/[.,]/g, ''), 10);
  return parseVozPrice(raw);
}

function formatVnd(amount) {
  const n = Number(amount);
  if (!Number.isFinite(n) || n <= 0) return 'Chưa có';
  return `${Math.round(n).toString().replace(/\B(?=(\d{3})+(?!\d))/g, '.')} đ`;
}

function formatTimeVN(dateInput = new Date()) {
  const d = typeof dateInput === 'string' || typeof dateInput === 'number' ? new Date(dateInput) : dateInput;
  if (Number.isNaN(d.getTime())) return '';
  const vn = new Date(d.getTime() + 7 * 3600 * 1000);
  const pad = (x) => String(x).padStart(2, '0');
  return `${pad(vn.getUTCDate())}/${pad(vn.getUTCMonth() + 1)} ${pad(vn.getUTCHours())}:${pad(vn.getUTCMinutes())}`;
}

function formatFullTimeVN(dateInput = new Date()) {
  const d = typeof dateInput === 'string' || typeof dateInput === 'number' ? new Date(dateInput) : dateInput;
  const vn = new Date(d.getTime() + 7 * 3600 * 1000);
  const pad = (x) => String(x).padStart(2, '0');
  return `${vn.getUTCFullYear()}-${pad(vn.getUTCMonth() + 1)}-${pad(vn.getUTCDate())} ${pad(vn.getUTCHours())}:${pad(vn.getUTCMinutes())}:${pad(vn.getUTCSeconds())}`;
}

// ============================================================================
// 3. PARSER CHO 6 NGUỒN DỮ LIỆU
// ============================================================================

function parseChototJson(jsonText) {
  const results = [];
  if (!jsonText) return results;
  let obj;
  try {
    obj = JSON.parse(jsonText);
  } catch {
    return results;
  }
  const ads = Array.isArray(obj?.ads) ? obj.ads : [];
  for (const ad of ads) {
    const listId = String(ad?.list_id ?? '').trim();
    const title = String(ad?.subject ?? '').trim();
    const price = parseInt(String(ad?.price ?? '0'), 10);
    if (!listId || !title || !Number.isFinite(price) || price <= 0) continue;

    const loc = [ad?.area_name, ad?.region_name].filter(Boolean).join(', ');
    let posted = String(ad?.date ?? '').trim();
    if (!posted && ad?.list_time) {
      posted = formatTimeVN(Number(ad.list_time));
    }
    const condition = String(ad?.elt_condition ?? '') === '1' ? 'new' : '2nd';
    results.push({
      id: `chotot:${listId}`,
      source: 'Chợ Tốt',
      condition,
      title,
      price,
      url: `https://www.chotot.com/${listId}.htm`,
      inStock: true,
      location: loc,
      postedAt: posted,
    });
  }
  return results;
}

function parsePhongVuJson(jsonText) {
  const results = [];
  if (!jsonText) return results;
  let obj;
  try {
    obj = JSON.parse(jsonText);
  } catch {
    return results;
  }
  const products = Array.isArray(obj?.data?.products) ? obj.data.products : [];
  for (const p of products) {
    const title = String(p?.name ?? '').trim();
    let price = parseInt(String(p?.latestPrice ?? '0'), 10);
    if (!Number.isFinite(price) || price <= 0) {
      price = parseInt(String(p?.supplierRetailPrice ?? '0'), 10);
    }
    const canon = String(p?.canonical ?? '').replace(/^\/+/, '').trim();
    if (!title || !Number.isFinite(price) || price <= 0 || !canon) continue;

    let inStock = true;
    if (p?.sellable === false) inStock = false;
    if (p?.totalAvailable !== undefined && String(p.totalAvailable) === '0') inStock = false;
    const sku = String(p?.sku || canon);

    results.push({
      id: `phongvu:${sku}`,
      source: 'Phong Vũ',
      condition: 'new',
      title,
      price,
      url: `https://phongvu.vn/${canon}`,
      inStock,
      location: 'Toàn quốc',
      postedAt: '',
    });
  }
  return results;
}

function parseGearVnHtml(html) {
  const results = [];
  if (!html) return results;
  const rx = /<a[^>]*class="[^"]*product-card[^"]*"[^>]*href="([^"]+)"[^>]*>([\s\S]*?)<\/a>/gi;
  let m;
  while ((m = rx.exec(html)) !== null) {
    const href = m[1].trim();
    const inner = m[2];
    if (!href.startsWith('/products/') && !href.startsWith('http')) continue;
    const url = href.startsWith('http') ? href : `https://gearvn.com${href}`;

    let title = '';
    const mH = inner.match(/<h[234][^>]*>([\s\S]*?)<\/h[234]>/i);
    if (mH) title = decodeHtmlText(mH[1]);
    if (!title) {
      const mAlt = inner.match(/<img[^>]*alt="([^"]+)"/i);
      if (mAlt) title = decodeHtmlText(mAlt[1]);
    }

    const plain = decodeHtmlText(inner);
    const cutIdx = plain.indexOf('Mua kèm');
    const priceArea = cutIdx > 0 ? plain.slice(0, cutIdx) : plain;
    const pm = [...priceArea.matchAll(/(\d{1,3}(?:\.\d{3}){1,3})\s*[đ₫]/g)];
    let price = 0;
    if (pm.length > 0) {
      price = parseInt(pm[pm.length - 1][1].replace(/[^\d]/g, ''), 10) || 0;
    }
    if (!title || price <= 0) continue;

    const inStock = !/hết hàng|liên hệ/i.test(plain);
    results.push({
      id: `gearvn:${href}`,
      source: 'GearVN',
      condition: 'new',
      title,
      price,
      url,
      inStock,
      location: 'TP.HCM / HN',
      postedAt: '',
    });
  }
  return results;
}

function parseTanDoanhHtml(html) {
  const results = [];
  if (!html) return results;
  const parts = String(html).split(/(?=<div[^>]*class="[^"]*product-small\s+col\b)/i);
  for (const blk of parts) {
    if (!blk.includes('woocommerce-loop-product__title')) continue;
    let mTitle = blk.match(
      /<a[^>]*href="([^"]+)"[^>]*class="[^"]*woocommerce-loop-product__title[^"]*"[^>]*>([\s\S]*?)<\/a>/i
    );
    if (!mTitle) {
      mTitle = blk.match(
        /<a[^>]*class="[^"]*woocommerce-loop-product__title[^"]*"[^>]*href="([^"]+)"[^>]*>([\s\S]*?)<\/a>/i
      );
    }
    if (!mTitle) continue;

    const url = mTitle[1].trim();
    const title = decodeHtmlText(mTitle[2]);

    let price = 0;
    const mIns = blk.match(/<ins[^>]*>[\s\S]*?<bdi>([\s\S]*?)<\/bdi>[\s\S]*?<\/ins>/i);
    if (mIns) {
      price = parseVndNumber(decodeHtmlText(mIns[1]));
    } else {
      const mBdi = blk.match(/<span[^>]*class="[^"]*woocommerce-Price-amount[^"]*"[^>]*>[\s\S]*?<bdi>([\s\S]*?)<\/bdi>/i);
      if (mBdi) price = parseVndNumber(decodeHtmlText(mBdi[1]));
    }
    if (!title || price <= 0) continue;

    const inStock = !/\boutofstock\b/i.test(blk);
    results.push({
      id: `tandoanh:${url}`,
      source: 'Tân Doanh',
      condition: 'new',
      title,
      price,
      url,
      inStock,
      location: 'TP.HCM',
      postedAt: '',
    });
  }
  return results;
}

function parseKccShopHtml(html) {
  const results = [];
  if (!html) return results;
  const parts = String(html).split(/(?=<div[^>]*data-type="product")/i);
  for (const blk of parts) {
    if (!blk.includes('data-type="product"')) continue;
    let mLink = blk.match(/<a[^>]*href="([^"]+)"[^>]*class="p-img"/i);
    if (!mLink) {
      mLink = blk.match(/<a[^>]*href="([^"]+)"[^>]*>\s*<h3[^>]*class="[^"]*p-name/i);
    }
    const mName = blk.match(/<h3[^>]*class="[^"]*p-name[^"]*"[^>]*>([\s\S]*?)<\/h3>/i);
    const mPrice = blk.match(/<p[^>]*class="[^"]*p-price[^"]*"[^>]*>([\s\S]*?)<\/p>/i);
    if (!mLink || !mName || !mPrice) continue;

    const href = mLink[1].trim();
    const url = href.startsWith('http') ? href : `https://kccshop.vn${href}`;
    const title = decodeHtmlText(mName[1]);
    const price = parseVndNumber(decodeHtmlText(mPrice[1]));
    if (!title || price <= 0) continue;

    const inStock = !/hết hàng|liên hệ/i.test(blk);
    results.push({
      id: `kccshop:${href}`,
      source: 'KCCShop',
      condition: 'new',
      title,
      price,
      url,
      inStock,
      location: 'Toàn quốc',
      postedAt: '',
    });
  }
  return results;
}

function parseVozPrefixMap(html) {
  const map = {};
  if (!html) return map;
  const rx = /<div class="structItem-title"[^>]*>([\s\S]*?)<\/div>/gi;
  let m;
  while ((m = rx.exec(html)) !== null) {
    const inner = m[1];
    const mTid = inner.match(/\/t\/[^"/]+\.(\d+)\//);
    if (!mTid) continue;
    const mLbl = inner.match(/<span class="label[^"]*"[^>]*>([\s\S]*?)<\/span>/i);
    if (mLbl) map[mTid[1]] = decodeHtmlText(mLbl[1]);
  }
  return map;
}

function extractXmlTag(block, tagName) {
  const rx = new RegExp(`<${tagName}[^>]*>([\\s\\S]*?)<\\/${tagName}>`, 'i');
  const m = block.match(rx);
  if (!m) return '';
  let val = m[1].trim();
  const cdata = val.match(/^<!\[CDATA\[([\s\S]*?)\]\]>$/);
  if (cdata) val = cdata[1];
  return val;
}

function parseVozF68Rss(rssXml, prefixMap = {}) {
  const results = [];
  if (!rssXml) return results;
  const itemRx = /<item\b[^>]*>([\s\S]*?)<\/item>/gi;
  let m;
  while ((m = itemRx.exec(rssXml)) !== null) {
    const blk = m[1];
    const threadTitle = decodeHtmlText(extractXmlTag(blk, 'title'));
    const rawLink = decodeHtmlEntities(extractXmlTag(blk, 'link')).trim();
    const cleanUrl = rawLink.replace(/\?.*$/, '');
    if (!threadTitle || !cleanUrl) continue;
    if (VOZ_BUY_THREAD_RX.test(threadTitle)) continue;

    const mTid = cleanUrl.match(/\.(\d+)\/?$/);
    const tid = mTid ? mTid[1] : '';

    let loc = 'VOZ F68';
    if (tid && prefixMap[tid]) {
      const pf = prefixMap[tid];
      if (pf === 'SG') loc = 'TP.HCM (VOZ SG)';
      else if (pf === 'HN') loc = 'Hà Nội (VOZ HN)';
      else if (pf === 'TQ') loc = 'Toàn quốc (VOZ TQ)';
      else loc = `VOZ (${pf})`;
    }

    const pubDate = extractXmlTag(blk, 'pubDate');
    const posted = pubDate ? formatTimeVN(pubDate) || pubDate : '';

    let rawHtml = extractXmlTag(blk, 'content:encoded');
    rawHtml = rawHtml
      .replace(/<(s|del|strike)\b[^>]*>[\s\S]*?<\/\1>/gi, ' ')
      .replace(/<blockquote[\s\S]*?<\/blockquote>/gi, ' ');
    const withNl = rawHtml.replace(/<br\s*\/?>|<\/p>|<\/div>|<\/li>/gi, '\n');
    const plainLines = withNl
      .split('\n')
      .map((ln) => decodeHtmlText(ln))
      .filter((ln) => ln.length >= 4);

    const firstBody = plainLines.slice(0, 3).join(' ');
    if (/mình cần tìm|cần tìm mua|cần mua\b|tìm mua\b|cần trade\b/i.test(firstBody)) continue;

    let lineIdx = 0;
    let emitted = false;
    for (const ln of plainLines) {
      if (/đã bán|đã bay|\bsold\b|tạm gạch|đã gạch|đã có chủ|đã pass/i.test(ln)) continue;
      const p = parseVozPrice(ln);
      if (p >= 500000 && p <= 50000000) {
        lineIdx += 1;
        emitted = true;
        const shortLine = ln.length > 140 ? `${ln.slice(0, 140)}...` : ln;
        results.push({
          id: `voz:${tid}:L${lineIdx}`,
          source: 'VOZ F68',
          condition: '2nd',
          title: `${shortLine} | [${threadTitle}]`,
          price: p,
          url: `${cleanUrl}#L${lineIdx}`,
          inStock: true,
          location: loc,
          postedAt: posted,
        });
      }
    }

    if (!emitted) {
      let pTitle = parseVozPrice(threadTitle);
      if (pTitle <= 0) pTitle = parseVozPrice(plainLines.join(' '));
      if (pTitle >= 500000 && pTitle <= 50000000) {
        results.push({
          id: `voz:${tid}:T`,
          source: 'VOZ F68',
          condition: '2nd',
          title: threadTitle,
          price: pTitle,
          url: cleanUrl,
          inStock: true,
          location: loc,
          postedAt: posted,
        });
      }
    }
  }
  return results;
}

// ============================================================================
// 4. SO KHỚP SẢN PHẨM & CHỌN DEAL CẢNH BÁO TELEGRAM
// ============================================================================

function testListingMatch(item, listing) {
  if (!item || !listing || !listing.title) return false;
  const price = Number(listing.price) || 0;
  if (price <= 0) return false;

  const minP = Number(item.minPrice) || 0;
  const maxP = Number(item.maxPrice) || 0;
  if (minP > 0 && price < minP) return false;
  if (maxP > 0 && price > maxP) return false;

  const normTitle = normalizeText(listing.title);
  const rawLower = String(listing.title).toLowerCase();

  const inc = Array.isArray(item.includeKeywords) ? item.includeKeywords : [];
  for (const kw of inc) {
    const k = String(kw ?? '').trim();
    if (!k) continue;
    if (!hasKeyword(normTitle, k) && !rawLower.includes(k.toLowerCase())) return false;
  }

  const any = Array.isArray(item.anyKeywords) ? item.anyKeywords.filter((x) => String(x ?? '').trim()) : [];
  if (any.length > 0) {
    const ok = any.some((kw) => {
      const k = String(kw).trim();
      return hasKeyword(normTitle, k) || rawLower.includes(k.toLowerCase());
    });
    if (!ok) return false;
  }

  const exc = [...(Array.isArray(item.excludeKeywords) ? item.excludeKeywords : []), ...GLOBAL_JUNK_KEYWORDS];
  for (const kw of exc) {
    const k = String(kw ?? '').trim();
    if (!k) continue;
    if (hasKeyword(normTitle, k) || rawLower.includes(k.toLowerCase())) return false;
  }

  return true;
}

function selectDealsToAlert(item, listings, notifiedMap = {}, minDropPercent = 5) {
  const alertCond = String(item?.alertCondition || 'any').trim().toLowerCase();
  const target = Number(item?.targetPrice) || 0;
  const alerts = [];

  for (const l of listings || []) {
    if (l.inStock === false) continue;
    const cond = String(l.condition || '').trim().toLowerCase();
    if ((alertCond === 'new' || alertCond === '2nd') && cond !== alertCond) continue;

    const price = Number(l.price) || 0;
    const isBelowTarget = target > 0 && price <= target;
    const isNew2nd = cond === '2nd' && Boolean(item?.alertAllNew2nd);
    if (!isBelowTarget && !isNew2nd) continue;

    const key = `${item.id}|${l.id}`;
    const prev = notifiedMap[key];
    let reason = '';
    let prevPrice = 0;

    if (!prev) {
      if (isBelowTarget && cond === '2nd') reason = 'Hàng 2nd đạt ngưỡng giá săn!';
      else if (isBelowTarget && cond === 'new') reason = 'Hàng mới đạt ngưỡng giá săn!';
      else if (isBelowTarget) reason = 'Đạt ngưỡng giá mục tiêu!';
      else reason = 'Tin 2nd người dùng MỚI đăng';
    } else {
      prevPrice = Number(prev.price) || 0;
      if (prevPrice > 0 && price < prevPrice) {
        const dropPct = ((prevPrice - price) / prevPrice) * 100;
        if (dropPct >= minDropPercent) {
          reason = `Giảm thêm ${dropPct.toFixed(1)}% so với lần trước!`;
        }
      }
    }

    if (reason) {
      alerts.push({
        key,
        id: l.id,
        source: l.source,
        condition: l.condition,
        title: l.title,
        price,
        prevPrice,
        url: l.url,
        location: l.location || '',
        reason,
      });
    }
  }
  return alerts;
}

function buildTelegramDealMessage(item, deal) {
  const badge = deal.condition === '2nd' ? '[2ND NGƯỜI DÙNG]' : '[HÀNG MỚI]';
  const locLine = deal.location ? `\n📍 Khu vực: ${escapeHtml(deal.location)}` : '';
  let prevLine = '';
  if (deal.prevPrice > 0 && deal.prevPrice !== deal.price) {
    const pct = (((deal.price - deal.prevPrice) / deal.prevPrice) * 100).toFixed(1);
    prevLine = `\n📉 Trước đó: ${formatVnd(deal.prevPrice)} (${pct}%)`;
  }
  const targetLine = item.targetPrice > 0 ? `\n🎯 Ngưỡng săn: ${formatVnd(item.targetPrice)}` : '';

  return [
    `🔥 <b>${badge} ${escapeHtml(item.name)}</b>`,
    `📌 <b>${escapeHtml(deal.reason)}</b>`,
    `💰 Giá: <b>${formatVnd(deal.price)}</b>${prevLine}${targetLine}`,
    `🏪 Nguồn: ${escapeHtml(deal.source)}${locLine}`,
    `📝 ${escapeHtml(deal.title)}`,
    `🔗 <a href="${escapeHtml(deal.url)}">Mở link xem / mua ngay</a>`,
  ].join('\n');
}

// ============================================================================
// 5. GỌI MẠNG (CÓ TIMEOUT) & GỬI TELEGRAM
// ============================================================================

async function fetchText(url, options = {}, timeoutMs = 10000) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  try {
    const headers = {
      'User-Agent': FETCH_UA,
      Accept: 'application/json, text/html, application/xml, */*;q=0.8',
      'Accept-Language': 'vi-VN,vi;q=0.9,en;q=0.8',
      ...(options.headers || {}),
    };
    const resp = await fetch(url, {
      method: options.method || 'GET',
      headers,
      body: options.body,
      redirect: 'follow',
      signal: controller.signal,
    });
    const text = await resp.text();
    if (!resp.ok) {
      return { ok: false, status: resp.status, text, error: `HTTP ${resp.status}` };
    }
    return { ok: true, status: resp.status, text, error: '' };
  } catch (err) {
    const msg = err?.name === 'AbortError' ? 'Quá thời gian chờ (timeout)' : String(err?.message || err);
    return { ok: false, status: 0, text: '', error: msg };
  } finally {
    clearTimeout(timer);
  }
}

async function scanSingleQuery(query, chototRegion = '') {
  const qEnc = encodeURIComponent(query);
  const qPlus = qEnc.replace(/%20/g, '+');

  let ctUrl = `https://gateway.chotot.com/v1/public/ad-listing?cg=5000&q=${qEnc}&limit=25&st=s,k`;
  if (chototRegion) ctUrl += `&region_v2=${encodeURIComponent(chototRegion)}`;

  const tasks = [
    {
      source: 'Chợ Tốt',
      run: () => fetchText(ctUrl, {}, 9000),
      parse: parseChototJson,
    },
    {
      source: 'Phong Vũ',
      run: () =>
        fetchText(
          'https://discovery.tekoapis.com/api/v2/search-skus-v2',
          {
            method: 'POST',
            headers: { 'Content-Type': 'application/json; charset=utf-8' },
            body: JSON.stringify({ terminalId: 4, page: 1, pageSize: 20, query, slug: '' }),
          },
          9000
        ),
      parse: parsePhongVuJson,
    },
    {
      source: 'GearVN',
      run: () => fetchText(`https://gearvn.com/search?type=product&q=${qPlus}`, {}, 10000),
      parse: parseGearVnHtml,
    },
    {
      source: 'Tân Doanh',
      run: () => fetchText(`https://tandoanh.vn/?s=${qPlus}&post_type=product`, {}, 10000),
      parse: parseTanDoanhHtml,
    },
    {
      source: 'KCCShop',
      run: () => fetchText(`https://kccshop.vn/tim?q=${qPlus}`, {}, 10000),
      parse: parseKccShopHtml,
    },
  ];

  const settled = await Promise.all(
    tasks.map(async (t) => {
      const res = await t.run();
      if (!res.ok) {
        return { listings: [], stat: { source: t.source, ok: false, rawCount: 0, error: res.error } };
      }
      const rows = t.parse(res.text);
      return { listings: rows, stat: { source: t.source, ok: true, rawCount: rows.length, error: '' } };
    })
  );

  const listings = [];
  const sourceStats = [];
  for (const s of settled) {
    listings.push(...s.listings);
    sourceStats.push(s.stat);
  }
  return { listings, sourceStats };
}

async function fetchVozF68Listings() {
  const [htmlRes, rssRes] = await Promise.all([
    fetchText('https://voz.vn/f/may-tinh-de-ban.68/', {}, 10000),
    fetchText('https://voz.vn/f/may-tinh-de-ban.68/index.rss', {}, 10000),
  ]);
  const prefixMap = htmlRes.ok ? parseVozPrefixMap(htmlRes.text) : {};
  if (!rssRes.ok) {
    return {
      listings: [],
      stat: { source: 'VOZ F68', ok: false, rawCount: 0, error: rssRes.error },
    };
  }
  const rows = parseVozF68Rss(rssRes.text, prefixMap);
  return {
    listings: rows,
    stat: { source: 'VOZ F68', ok: true, rawCount: rows.length, error: '' },
  };
}

async function sendTelegramMessage(botToken, chatId, htmlText) {
  const token = String(botToken || '').trim();
  const chat = String(chatId || '').trim();
  if (!token || !chat) return { ok: false, error: 'Chưa cấu hình Bot Token hoặc Chat ID' };

  const res = await fetchText(
    `https://api.telegram.org/bot${token}/sendMessage`,
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json; charset=utf-8' },
      body: JSON.stringify({
        chat_id: chat,
        text: htmlText,
        parse_mode: 'HTML',
        disable_web_page_preview: false,
      }),
    },
    10000
  );
  let parsed = null;
  try {
    parsed = JSON.parse(res.text);
  } catch {
    // ignore
  }
  if (!res.ok) {
    const desc = parsed?.description || '';
    if (/chat not found/i.test(desc)) {
      return {
        ok: false,
        error: 'Không tìm thấy Chat ID (chat not found). Chat ID cá nhân phải là dãy SỐ (lấy qua @userinfobot), không dùng @username; và nhớ bấm Start (/start) với bot trước.',
      };
    }
    if (/unauthorized/i.test(desc) || res.status === 401) {
      return { ok: false, error: 'Bot Token không đúng (Telegram Unauthorized).' };
    }
    if (/bot was blocked/i.test(desc)) {
      return { ok: false, error: 'Bot đang bị chặn trên Telegram — mở bot và bấm Start lại.' };
    }
    return { ok: false, error: desc ? `Telegram (${res.error}): ${desc}` : res.error };
  }
  if (parsed?.ok) return { ok: true, messageId: parsed.result?.message_id || 0, error: '' };
  return { ok: false, error: parsed?.description || 'Telegram trả về ok=false' };
}

// ============================================================================
// 6. KIỂM TRA ĐẦU VÀO, BẢO MẬT, LƯU TRỮ KV & LỊCH QUÉT (CRON)
// ============================================================================

function getEffectiveSecrets(env, settings) {
  const botToken = String(env?.TELEGRAM_BOT_TOKEN || settings?.telegramBotToken || '').trim();
  const chatId = String(env?.TELEGRAM_CHAT_ID || settings?.telegramChatId || '').trim();
  const pin = String(env?.APP_PIN || settings?.appPin || '').trim();
  return {
    botToken,
    chatId,
    pin,
    pinFromEnv: Boolean(env?.APP_PIN),
    telegramFromEnv: Boolean(env?.TELEGRAM_BOT_TOKEN),
  };
}

function maskToken(token) {
  const t = String(token || '').trim();
  if (!t) return '';
  if (t.length <= 10) return '••••••';
  return `${t.slice(0, 5)}••••${t.slice(-4)}`;
}

function timingSafeEqual(a, b) {
  const sa = String(a || '');
  const sb = String(b || '');
  if (sa.length !== sb.length) return false;
  let diff = 0;
  for (let i = 0; i < sa.length; i += 1) {
    diff |= sa.charCodeAt(i) ^ sb.charCodeAt(i);
  }
  return diff === 0;
}

function splitKeywordsInput(val) {
  if (Array.isArray(val)) {
    return val.map((x) => String(x ?? '').trim()).filter(Boolean);
  }
  return String(val ?? '')
    .split(/[,|\n]/)
    .map((x) => x.trim())
    .filter(Boolean);
}

function slugifyId(name) {
  const base = normalizeText(name).trim().replace(/\s+/g, '-').slice(0, 36);
  return base || `item-${Date.now()}`;
}

function sanitizeWatchlistItem(raw, existingIds = new Set()) {
  const name = String(raw?.name ?? '').trim();
  const query = String(raw?.query ?? '').trim();
  if (!name) return { ok: false, error: 'Tên sản phẩm không được để trống' };
  if (!query) return { ok: false, error: 'Từ khóa tìm kiếm không được để trống' };

  const minPrice = parseUserPrice(raw?.minPrice);
  const maxPrice = parseUserPrice(raw?.maxPrice);
  const targetPrice = parseUserPrice(raw?.targetPrice);
  if (minPrice > 0 && maxPrice > 0 && minPrice > maxPrice) {
    return { ok: false, error: 'Giá sàn không được lớn hơn giá trần' };
  }

  let id = String(raw?.id ?? '').trim();
  if (!id) {
    id = slugifyId(name);
    let suffix = 2;
    while (existingIds.has(id)) {
      id = `${slugifyId(name)}-${suffix}`;
      suffix += 1;
    }
  }

  const alertCondRaw = String(raw?.alertCondition || 'any').trim().toLowerCase();
  const alertCondition = ['new', '2nd', 'any'].includes(alertCondRaw) ? alertCondRaw : 'any';

  return {
    ok: true,
    item: {
      id,
      name,
      query,
      extraQueries: splitKeywordsInput(raw?.extraQueries),
      includeKeywords: splitKeywordsInput(raw?.includeKeywords),
      anyKeywords: splitKeywordsInput(raw?.anyKeywords),
      excludeKeywords: splitKeywordsInput(raw?.excludeKeywords),
      minPrice,
      maxPrice,
      targetPrice,
      alertCondition,
      enabled: raw?.enabled !== false,
      alertAllNew2nd: Boolean(raw?.alertAllNew2nd),
    },
  };
}

async function kvGetJson(kv, key, fallback) {
  if (!kv) return structuredClone(fallback);
  try {
    const val = await kv.get(key, 'json');
    return val ?? structuredClone(fallback);
  } catch {
    return structuredClone(fallback);
  }
}

async function kvPutJson(kv, key, data) {
  if (!kv) return;
  await kv.put(key, JSON.stringify(data));
}

async function loadConfig(env) {
  const stored = await kvGetJson(env?.DEAL_KV, KV_KEYS.CONFIG, null);
  if (!stored) {
    return {
      watchlist: structuredClone(DEFAULT_WATCHLIST),
      settings: structuredClone(DEFAULT_SETTINGS),
    };
  }
  return {
    watchlist: Array.isArray(stored.watchlist) ? stored.watchlist : structuredClone(DEFAULT_WATCHLIST),
    settings: { ...DEFAULT_SETTINGS, ...(stored.settings || {}) },
  };
}

async function scanItems(env, options = {}) {
  const { onlyItemId = '', skipTelegram = false, maxQueries = 2 } = options;
  const config = await loadConfig(env);
  const resultsState = await kvGetJson(env?.DEAL_KV, KV_KEYS.RESULTS, {
    lastScanAt: '',
    items: {},
    vozCache: { atMs: 0, listings: [], stat: null },
    cronCursor: 0,
  });
  const metaState = await kvGetJson(env?.DEAL_KV, KV_KEYS.META, {
    history: {},
    notified: {},
  });

  const secrets = getEffectiveSecrets(env, config.settings);
  const enabledItems = config.watchlist.filter((x) => x.enabled);
  let targets = [];

  if (onlyItemId) {
    targets = config.watchlist.filter((x) => x.id === onlyItemId);
  } else {
    // Chia lượt an toàn để không bao giờ vượt giới hạn 50 subrequest của Cloudflare Free
    const startIdx = enabledItems.length > 0 ? (resultsState.cronCursor || 0) % enabledItems.length : 0;
    let usedQueries = 0;
    let scannedCount = 0;
    for (let i = 0; i < enabledItems.length; i += 1) {
      const idx = (startIdx + i) % enabledItems.length;
      const item = enabledItems[idx];
      const qCount = 1 + (Array.isArray(item.extraQueries) ? item.extraQueries.length : 0);
      if (targets.length > 0 && usedQueries + qCount > maxQueries) break;
      targets.push(item);
      usedQueries += qCount;
      scannedCount += 1;
    }
    resultsState.cronCursor = enabledItems.length > 0 ? (startIdx + scannedCount) % enabledItems.length : 0;
  }

  // Dùng cache VOZ F68 trong 4 phút để bấm quét từng món trên iPhone không tải lặp VOZ
  const nowMs = Date.now();
  const nowStr = formatFullTimeVN(nowMs);
  let vozRes;
  if (resultsState.vozCache && nowMs - (resultsState.vozCache.atMs || 0) < 4 * 60 * 1000 && resultsState.vozCache.stat) {
    vozRes = { listings: resultsState.vozCache.listings || [], stat: resultsState.vozCache.stat };
  } else {
    vozRes = await fetchVozF68Listings();
    resultsState.vozCache = { atMs: nowMs, listings: vozRes.listings, stat: vozRes.stat };
  }

  const summary = [];
  let alertsSent = 0;
  let metaChanged = false;

  for (const item of targets) {
    const queries = [item.query, ...(Array.isArray(item.extraQueries) ? item.extraQueries : [])].filter(Boolean);
    const rawListings = [];
    const stats = [];

    for (const q of queries) {
      const res = await scanSingleQuery(q, config.settings.chototRegion || '');
      rawListings.push(...res.listings);
      stats.push(...res.sourceStats);
    }

    if (vozRes.listings.length > 0) rawListings.push(...vozRes.listings);
    if (vozRes.stat) stats.push(vozRes.stat);

    const seenUrls = new Set();
    const matched = [];
    for (const l of rawListings) {
      if (seenUrls.has(l.url)) continue;
      if (testListingMatch(item, l)) {
        seenUrls.add(l.url);
        matched.push(l);
      }
    }

    matched.sort((a, b) => {
      if (a.inStock !== b.inStock) return a.inStock ? -1 : 1;
      return a.price - b.price;
    });

    const inStock = matched.filter((x) => x.inStock);
    const bestOverall = inStock[0] || null;
    const minNew = inStock.find((x) => x.condition === 'new') || null;
    const min2nd = inStock.find((x) => x.condition === '2nd') || null;

    if (bestOverall) {
      const hList = Array.isArray(metaState.history[item.id]) ? metaState.history[item.id] : [];
      hList.push({
        at: nowStr,
        minPrice: bestOverall.price,
        source: bestOverall.source,
        minNew: minNew ? minNew.price : null,
        min2nd: min2nd ? min2nd.price : null,
        count: matched.length,
      });
      metaState.history[item.id] = hList.slice(-60);
      metaChanged = true;
    }

    const minDrop = Number(config.settings.minDropPercent) || 5;
    const alerts = selectDealsToAlert(item, matched, metaState.notified, minDrop);
    // Giới hạn tối đa 3 tin Telegram / món / lượt để không bị spam hoặc vượt subrequest
    for (const al of alerts.slice(0, 3)) {
      if (!skipTelegram && config.settings.telegramEnabled && secrets.botToken && secrets.chatId) {
        const msg = buildTelegramDealMessage(item, al);
        const sendRes = await sendTelegramMessage(secrets.botToken, secrets.chatId, msg);
        if (sendRes.ok) {
          metaState.notified[al.key] = { price: al.price, at: nowStr, title: al.title };
          alertsSent += 1;
          metaChanged = true;
        }
      }
    }

    resultsState.items[item.id] = {
      itemId: item.id,
      itemName: item.name,
      targetPrice: item.targetPrice,
      scannedAt: nowStr,
      bestPrice: bestOverall ? bestOverall.price : null,
      bestNew: minNew ? minNew.price : null,
      best2nd: min2nd ? min2nd.price : null,
      totalFound: matched.length,
      listings: matched.slice(0, 40),
      sourceStats: stats,
    };

    summary.push({
      itemId: item.id,
      name: item.name,
      found: matched.length,
      bestNew: minNew ? minNew.price : null,
      best2nd: min2nd ? min2nd.price : null,
      alertsFound: alerts.length,
    });
  }

  resultsState.lastScanAt = nowStr;
  await kvPutJson(env?.DEAL_KV, KV_KEYS.RESULTS, resultsState);
  if (metaChanged) {
    await kvPutJson(env?.DEAL_KV, KV_KEYS.META, metaState);
  }

  return { scannedAt: nowStr, summary, alertsSent };
}

// ============================================================================
// 7. GIAO DIỆN WEB APP CHO IPHONE (PWA)
// ============================================================================

const APP_ICON_SVG = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512">
  <defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0%" stop-color="#0ea5e9"/><stop offset="100%" stop-color="#2563eb"/></linearGradient></defs>
  <rect width="512" height="512" rx="112" fill="url(#g)"/>
  <circle cx="256" cy="256" r="150" fill="none" stroke="#fff" stroke-width="24" opacity="0.25"/>
  <circle cx="256" cy="256" r="96" fill="none" stroke="#fff" stroke-width="24" opacity="0.5"/>
  <path d="M256 106v150l104 60" fill="none" stroke="#fff" stroke-width="28" stroke-linecap="round" stroke-linejoin="round"/>
  <circle cx="256" cy="256" r="22" fill="#facc15"/>
</svg>`;

const APP_MANIFEST = JSON.stringify({
  name: 'Săn Giá PC',
  short_name: 'Săn Giá PC',
  start_url: '/',
  display: 'standalone',
  background_color: '#0b1120',
  theme_color: '#0b1120',
  icons: [{ src: '/icon.svg', sizes: 'any', type: 'image/svg+xml' }],
});

const PWA_HTML = `<!DOCTYPE html>
<html lang="vi">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,viewport-fit=cover">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
<meta name="apple-mobile-web-app-title" content="Săn Giá PC">
<meta name="theme-color" content="#0b1120">
<link rel="manifest" href="/manifest.json">
<link rel="apple-touch-icon" href="/icon.svg">
<title>Săn Giá PC — iPhone</title>
<style>
:root{
  --bg:#0b1120;--card:#131c31;--card2:#1a2640;--line:#24324d;
  --text:#f1f5f9;--muted:#94a3b8;--accent:#38bdf8;--accent2:#2563eb;
  --ok:#22c55e;--warn:#f59e0b;--bad:#ef4444;
  --safe-top:env(safe-area-inset-top,0px);--safe-bot:env(safe-area-inset-bottom,0px);
}
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
html,body{max-width:100%;overflow-x:hidden}
body{
  margin:0;background:var(--bg);color:var(--text);
  font-family:-apple-system,BlinkMacSystemFont,"SF Pro Text","Segoe UI",Roboto,sans-serif;
  font-size:15px;line-height:1.45;
  padding-top:calc(58px + var(--safe-top));
  padding-bottom:calc(74px + var(--safe-bot));
}
.topbar{
  position:fixed;top:0;left:0;right:0;z-index:20;
  background:rgba(11,17,32,.88);backdrop-filter:blur(16px);-webkit-backdrop-filter:blur(16px);
  border-bottom:1px solid var(--line);
  padding:calc(10px + var(--safe-top)) 14px 10px;
  display:flex;align-items:center;justify-content:space-between;gap:10px;
}
.topbar h1{margin:0;font-size:18px;font-weight:700;letter-spacing:-.2px}
.topbar .sub{font-size:11px;color:var(--muted)}
.btn{
  border:0;border-radius:10px;padding:9px 13px;font-size:14px;font-weight:600;
  cursor:pointer;display:inline-flex;align-items:center;justify-content:center;gap:6px;
  background:var(--card2);color:var(--text);
}
.btn-primary{background:linear-gradient(135deg,#0ea5e9,#2563eb);color:#fff}
.btn-ok{background:#16a34a;color:#fff}
.btn-danger{background:rgba(239,68,68,.16);color:#fca5a5}
.btn-sm{padding:6px 10px;font-size:13px;border-radius:8px}
.btn:disabled{opacity:.5}
.wrap{max-width:680px;margin:0 auto;padding:12px 14px}
.progress{
  display:none;background:var(--card);border:1px solid var(--line);border-radius:12px;
  padding:10px 12px;margin-bottom:12px;font-size:13px;color:var(--accent);
}
.progress.show{display:block}
.banner{
  background:rgba(245,158,11,.12);border:1px solid rgba(245,158,11,.35);
  color:#fde68a;border-radius:12px;padding:10px 12px;margin-bottom:12px;font-size:13px;
}
.card{
  background:var(--card);border:1px solid var(--line);border-radius:16px;
  padding:14px;margin-bottom:12px;
}
.card-head{display:flex;justify-content:space-between;align-items:flex-start;gap:10px}
.card-title{font-size:16px;font-weight:700;margin:0 0 4px}
.pill-row{display:flex;flex-wrap:wrap;gap:6px;margin-top:8px}
.pill{
  font-size:12px;padding:4px 8px;border-radius:999px;background:var(--card2);color:var(--muted);
  display:inline-flex;align-items:center;gap:4px;
}
.pill.hit{background:rgba(34,197,94,.18);color:#86efac;font-weight:700}
.pill.new{background:rgba(56,189,248,.14);color:#7dd3fc}
.pill.used{background:rgba(245,158,11,.15);color:#fcd34d}
.pill.err{background:rgba(239,68,68,.16);color:#fca5a5}
.price-grid{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:8px;margin-top:10px}
.pbox{background:var(--bg);border:1px solid var(--line);border-radius:11px;padding:8px 9px;min-width:0}
.pbox .lbl{font-size:11px;color:var(--muted);white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.pbox .val{font-size:13px;font-weight:700;margin-top:2px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.val.good{color:var(--ok)}
.listings{margin-top:10px;border-top:1px solid var(--line);padding-top:8px}
.filter-bar{display:flex;gap:6px;margin-bottom:8px;overflow-x:auto}
.chip{
  border:1px solid var(--line);background:transparent;color:var(--muted);
  border-radius:999px;padding:5px 10px;font-size:12px;font-weight:600;white-space:nowrap;
}
.chip.active{background:var(--accent2);border-color:var(--accent2);color:#fff}
.deal-item{
  display:block;text-decoration:none;color:inherit;
  background:var(--bg);border:1px solid var(--line);border-radius:12px;
  padding:10px 11px;margin-bottom:8px;
}
.deal-item.hit{border-color:rgba(34,197,94,.55)}
.deal-top{display:flex;justify-content:space-between;align-items:center;gap:8px}
.deal-price{font-size:15px;font-weight:800;color:var(--accent)}
.deal-item.hit .deal-price{color:var(--ok)}
.deal-meta{font-size:12px;color:var(--muted);margin-top:3px}
.deal-title{font-size:13px;margin-top:5px;color:var(--text)}
.tabbar{
  position:fixed;bottom:0;left:0;right:0;z-index:20;
  background:rgba(11,17,32,.92);backdrop-filter:blur(16px);-webkit-backdrop-filter:blur(16px);
  border-top:1px solid var(--line);
  padding:6px 10px calc(8px + var(--safe-bot));
  display:grid;grid-template-columns:1fr 1fr 1fr;gap:6px;
}
.tabbtn{
  border:0;background:transparent;color:var(--muted);padding:6px 4px;border-radius:10px;
  font-size:12px;font-weight:600;display:flex;flex-direction:column;align-items:center;gap:2px;
}
.tabbtn .ic{font-size:18px;line-height:1}
.tabbtn.active{color:var(--accent);background:rgba(56,189,248,.1)}
.view{display:none}
.view.active{display:block}
label{display:block;font-size:12px;color:var(--muted);margin:10px 0 4px;font-weight:600}
input,select,textarea{
  width:100%;background:var(--bg);color:var(--text);border:1px solid var(--line);
  border-radius:10px;padding:10px 11px;font-size:15px;font-family:inherit;
}
textarea{min-height:64px;resize:vertical}
.row2{display:grid;grid-template-columns:minmax(0,1fr) minmax(0,1fr);gap:8px}
.switch-row{display:flex;align-items:center;justify-content:space-between;padding:8px 0}
.switch-row input[type=checkbox]{width:22px;height:22px}
.toast{
  position:fixed;left:50%;bottom:calc(82px + var(--safe-bot));transform:translateX(-50%);
  background:#1e293b;color:#fff;border:1px solid var(--line);border-radius:999px;
  padding:9px 16px;font-size:13px;font-weight:600;z-index:50;display:none;max-width:90%;text-align:center;
}
.toast.show{display:block}
.pin-overlay{
  position:fixed;inset:0;z-index:100;background:var(--bg);
  display:none;align-items:center;justify-content:center;padding:24px;
}
.pin-overlay.show{display:flex}
.pin-box{width:100%;max-width:340px;background:var(--card);border:1px solid var(--line);border-radius:18px;padding:20px;text-align:center}
.empty{text-align:center;color:var(--muted);padding:26px 12px;font-size:14px}
</style>
</head>
<body>
<header class="topbar">
  <div>
    <h1>Săn Giá PC</h1>
    <div class="sub" id="lastScanLabel">Đang tải dữ liệu...</div>
  </div>
  <button class="btn btn-primary btn-sm" id="btnScanAll">Quét tất cả</button>
</header>

<main class="wrap">
  <div id="kvBanner" class="banner" style="display:none"></div>
  <div id="progressBox" class="progress"></div>

  <!-- TAB 1: KẾT QUẢ SĂN GIÁ -->
  <section id="view-deals" class="view active">
    <div id="dealsContainer"></div>
  </section>

  <!-- TAB 2: DANH SÁCH MÓN SĂN -->
  <section id="view-watchlist" class="view">
    <div class="card">
      <div class="card-head">
        <div class="card-title" id="formTitle">Thêm món cần săn</div>
        <button class="btn btn-sm" id="btnResetForm" style="display:none">Hủy sửa</button>
      </div>
      <input type="hidden" id="fId">
      <label>Tên món hiển thị</label>
      <input id="fName" placeholder="VD: VGA RX 9060 XT 16GB">
      <div class="row2">
        <div>
          <label>Từ khóa tìm kiếm chính</label>
          <input id="fQuery" placeholder="VD: rx 9060 xt 16gb">
        </div>
        <div>
          <label>Từ khóa phụ (cách dấu phẩy)</label>
          <input id="fExtra" placeholder="VD: b550m">
        </div>
      </div>
      <div class="row2">
        <div>
          <label>Giá mục tiêu (VD: 1tr5, 11tr)</label>
          <input id="fTarget" placeholder="11tr">
        </div>
        <div>
          <label>Loại hàng cảnh báo</label>
          <select id="fAlertCond">
            <option value="any">Cả hàng mới & 2nd</option>
            <option value="new">Chỉ hàng mới</option>
            <option value="2nd">Chỉ hàng 2nd</option>
          </select>
        </div>
      </div>
      <div class="row2">
        <div>
          <label>Giá sàn (lọc tin rác)</label>
          <input id="fMin" placeholder="6tr">
        </div>
        <div>
          <label>Giá trần</label>
          <input id="fMax" placeholder="18tr">
        </div>
      </div>
      <label>Từ khóa BẮT BUỘC có (cách nhau dấu phẩy)</label>
      <input id="fInc" placeholder="9060, xt">
      <label>Có ÍT NHẤT 1 từ khóa (tùy chọn)</label>
      <input id="fAny" placeholder="16gb, 16g">
      <label>Từ khóa LOẠI TRỪ (cách nhau dấu phẩy)</label>
      <textarea id="fExc" placeholder="8gb, 3 fan, combo, bộ pc"></textarea>
      <div class="switch-row">
        <span>Đang bật săn món này</span>
        <input type="checkbox" id="fEnabled" checked>
      </div>
      <div class="switch-row">
        <span>Báo mọi tin 2nd mới đăng (kể cả trên giá mục tiêu)</span>
        <input type="checkbox" id="fAll2nd">
      </div>
      <button class="btn btn-primary" style="width:100%;margin-top:8px" id="btnSaveItem">Lưu món săn</button>
    </div>
    <div id="watchlistContainer"></div>
  </section>

  <!-- TAB 3: CÀI ĐẶT & TELEGRAM -->
  <section id="view-settings" class="view">
    <div class="card">
      <div class="card-title">Cảnh báo Telegram</div>
      <div class="switch-row">
        <span>Bật gửi cảnh báo Telegram tự động</span>
        <input type="checkbox" id="sTgEnabled">
      </div>
      <label>Bot Token (tạo qua @BotFather)</label>
      <input id="sTgToken" type="password" placeholder="Để trống nếu giữ nguyên token cũ">
      <div class="sub" id="sTgTokenHint" style="margin-top:4px;color:var(--muted);font-size:12px"></div>
      <label>Chat ID (lấy qua @userinfobot)</label>
      <input id="sTgChat" placeholder="VD: 123456789">
      <div class="row2" style="margin-top:12px">
        <button class="btn" id="btnTestTg">Gửi tin test</button>
        <button class="btn btn-ok" id="btnSaveSettings">Lưu cài đặt</button>
      </div>
    </div>

    <div class="card">
      <div class="card-title">Lọc khu vực & Bảo mật</div>
      <label>Khu vực Chợ Tốt</label>
      <select id="sRegion">
        <option value="">Toàn quốc</option>
        <option value="13000">TP. Hồ Chí Minh</option>
        <option value="12000">Hà Nội</option>
        <option value="3017">Đà Nẵng</option>
      </select>
      <label>Báo lại khi giá giảm thêm tối thiểu (%)</label>
      <input id="sDrop" type="number" min="1" max="50" value="5">
      <label>Mã PIN khóa ứng dụng (để trống nếu không khóa)</label>
      <input id="sPin" type="password" placeholder="Nhập PIN mới (VD: 2468)">
      <div class="sub" id="sPinHint" style="margin-top:4px;color:var(--muted);font-size:12px"></div>
      <button class="btn btn-ok" style="width:100%;margin-top:12px" id="btnSaveSettings2">Lưu toàn bộ cài đặt</button>
    </div>
  </section>
</main>

<nav class="tabbar">
  <button class="tabbtn active" data-tab="deals"><span class="ic">🔥</span><span>Săn giá</span></button>
  <button class="tabbtn" data-tab="watchlist"><span class="ic">📋</span><span>Danh sách</span></button>
  <button class="tabbtn" data-tab="settings"><span class="ic">⚙️</span><span>Cài đặt</span></button>
</nav>

<div id="pinOverlay" class="pin-overlay">
  <div class="pin-box">
    <h2 style="margin:0 0 6px;font-size:18px">Nhập mã PIN</h2>
    <p style="margin:0 0 14px;color:var(--muted);font-size:13px">Ứng dụng đang được khóa bằng mã PIN</p>
    <input id="pinInput" type="password" inputmode="numeric" placeholder="Nhập mã PIN..." style="text-align:center;font-size:18px;letter-spacing:4px">
    <button class="btn btn-primary" style="width:100%;margin-top:12px" id="btnUnlock">Mở khóa</button>
  </div>
</div>

<div id="toast" class="toast"></div>

<script>
const state = {
  watchlist: [],
  results: { lastScanAt: '', items: {} },
  settings: {},
  expanded: {},
  filters: {},
  pin: localStorage.getItem('deal_radar_pin') || '',
};

const $ = (id) => document.getElementById(id);
function esc(s){return String(s??'').replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;');}
function fmtVnd(n){const v=Number(n);if(!Number.isFinite(v)||v<=0)return 'Chưa có';return Math.round(v).toString().replace(/\\B(?=(\\d{3})+(?!\\d))/g,'.')+' đ';}
function toast(msg){const el=$('toast');el.textContent=msg;el.classList.add('show');clearTimeout(el._t);el._t=setTimeout(()=>el.classList.remove('show'),2600);}

async function api(path, opts = {}) {
  const headers = { 'Content-Type': 'application/json', ...(opts.headers || {}) };
  if (state.pin) headers['X-App-Pin'] = state.pin;
  const resp = await fetch(path, { ...opts, headers });
  if (resp.status === 401) {
    $('pinOverlay').classList.add('show');
    throw new Error('Cần nhập đúng mã PIN');
  }
  const data = await resp.json().catch(() => ({}));
  if (!resp.ok) throw new Error(data.error || ('Lỗi HTTP ' + resp.status));
  return data;
}

async function loadAll() {
  try {
    const data = await api('/api/status');
    $('pinOverlay').classList.remove('show');
    state.watchlist = data.watchlist || [];
    state.results = data.results || { lastScanAt: '', items: {} };
    state.settings = data.settings || {};
    if (!data.kvReady) {
      $('kvBanner').style.display = 'block';
      $('kvBanner').textContent = 'Chưa gắn kho lưu trữ DEAL_KV trên Cloudflare — dữ liệu sẽ không lưu lại sau khi tải lại trang.';
    } else {
      $('kvBanner').style.display = 'none';
    }
    $('lastScanLabel').textContent = state.results.lastScanAt ? ('Quét gần nhất: ' + state.results.lastScanAt) : 'Chưa quét lần nào — bấm Quét tất cả';
    renderDeals();
    renderWatchlist();
    renderSettings();
  } catch (err) {
    toast(err.message);
  }
}

function renderDeals() {
  const box = $('dealsContainer');
  const active = state.watchlist.filter((x) => x.enabled);
  if (active.length === 0) {
    box.innerHTML = '<div class="empty">Chưa có món nào được bật. Chuyển sang mục Danh sách để thêm.</div>';
    return;
  }
  box.innerHTML = active.map((item) => {
    const r = (state.results.items || {})[item.id] || null;
    const ac = item.alertCondition || 'any';
    const refPrice = ac === 'new' ? r?.bestNew : (ac === '2nd' ? r?.best2nd : r?.bestPrice);
    const isHit = Boolean(r && refPrice && item.targetPrice > 0 && refPrice <= item.targetPrice);
    const isExp = Boolean(state.expanded[item.id]);
    const flt = state.filters[item.id] || 'all';
    const allListings = r?.listings || [];
    const shown = allListings.filter((l) => {
      if (flt === 'new') return l.condition === 'new';
      if (flt === '2nd') return l.condition === '2nd';
      if (flt === 'stock') return l.inStock !== false;
      return true;
    });

    const statsHtml = (r?.sourceStats || []).map((s) =>
      '<span class="pill ' + (s.ok ? '' : 'err') + '">' + esc(s.source) + ': ' + (s.ok ? s.rawCount : esc(s.error || 'Lỗi')) + '</span>'
    ).join('');

    let listingsHtml = '';
    if (isExp) {
      listingsHtml = '<div class="listings">'
        + '<div class="filter-bar">'
        + ['all:Tất cả (' + allListings.length + ')', 'new:Hàng mới', '2nd:Hàng 2nd', 'stock:Còn hàng'].map((pair) => {
            const [k, lbl] = pair.split(':');
            return '<button class="chip ' + (flt === k ? 'active' : '') + '" data-flt="' + esc(item.id) + '|' + k + '">' + esc(lbl) + '</button>';
          }).join('')
        + '</div>'
        + (shown.length === 0
            ? '<div class="empty" style="padding:12px">Không có tin nào khớp bộ lọc này.</div>'
            : shown.map((l) => {
                const condOk = (ac === 'new' || ac === '2nd') ? l.condition === ac : true;
                const dealHit = condOk && item.targetPrice > 0 && l.price <= item.targetPrice && l.inStock !== false;
                return '<a class="deal-item ' + (dealHit ? 'hit' : '') + '" href="' + esc(l.url) + '" target="_blank" rel="noopener">'
                  + '<div class="deal-top">'
                  + '<span class="deal-price">' + fmtVnd(l.price) + (dealHit ? ' 🔥' : '') + '</span>'
                  + '<span class="pill ' + (l.condition === '2nd' ? 'used' : 'new') + '">' + (l.condition === '2nd' ? '2nd' : 'Mới') + ' · ' + esc(l.source) + '</span>'
                  + '</div>'
                  + '<div class="deal-title">' + esc(l.title) + '</div>'
                  + '<div class="deal-meta">'
                  + (l.inStock === false ? '⚠️ Hết hàng · ' : '')
                  + (l.location ? esc(l.location) : '')
                  + (l.postedAt ? ' · ' + esc(l.postedAt) : '')
                  + '</div></a>';
              }).join(''))
        + (statsHtml ? '<div class="pill-row">' + statsHtml + '</div>' : '')
        + '</div>';
    }

    return '<div class="card">'
      + '<div class="card-head">'
      + '<div><div class="card-title">' + esc(item.name) + '</div>'
      + '<div class="pill-row">'
      + (isHit ? '<span class="pill hit">🔥 Đạt giá săn</span>' : '')
      + '<span class="pill">Khớp: ' + (r ? r.totalFound : 0) + ' tin</span>'
      + (r?.scannedAt ? '<span class="pill">' + esc(r.scannedAt.slice(11, 16)) + '</span>' : '')
      + '</div></div>'
      + '<button class="btn btn-sm" data-scan-one="' + esc(item.id) + '">Quét</button>'
      + '</div>'
      + '<div class="price-grid">'
      + '<div class="pbox"><div class="lbl">Mục tiêu</div><div class="val">' + fmtVnd(item.targetPrice) + '</div></div>'
      + '<div class="pbox"><div class="lbl">Rẻ nhất (Mới)</div><div class="val ' + (r?.bestNew && item.targetPrice > 0 && r.bestNew <= item.targetPrice ? 'good' : '') + '">' + fmtVnd(r?.bestNew) + '</div></div>'
      + '<div class="pbox"><div class="lbl">Rẻ nhất (2nd)</div><div class="val ' + (r?.best2nd && item.targetPrice > 0 && r.best2nd <= item.targetPrice ? 'good' : '') + '">' + fmtVnd(r?.best2nd) + '</div></div>'
      + '</div>'
      + '<button class="btn btn-sm" style="width:100%;margin-top:10px" data-toggle="' + esc(item.id) + '">' + (isExp ? 'Thu gọn danh sách ▲' : 'Xem ' + allListings.length + ' kết quả chi tiết ▼') + '</button>'
      + listingsHtml
      + '</div>';
  }).join('');
}

function renderWatchlist() {
  const box = $('watchlistContainer');
  box.innerHTML = state.watchlist.map((it) =>
    '<div class="card">'
    + '<div class="card-head">'
    + '<div><div class="card-title">' + esc(it.name) + (it.enabled ? '' : ' (Đang tắt)') + '</div>'
    + '<div class="sub">Tìm: ' + esc(it.query) + ' · Mục tiêu: ' + fmtVnd(it.targetPrice) + '</div></div>'
    + '<div style="display:flex;gap:6px">'
    + '<button class="btn btn-sm" data-toggle-en="' + esc(it.id) + '">' + (it.enabled ? 'Tạm tắt' : 'Bật lại') + '</button>'
    + '<button class="btn btn-sm" data-edit="' + esc(it.id) + '">Sửa</button>'
    + '<button class="btn btn-sm btn-danger" data-del="' + esc(it.id) + '">Xóa</button>'
    + '</div></div></div>'
  ).join('');
}

function renderSettings() {
  const s = state.settings;
  $('sTgEnabled').checked = Boolean(s.telegramEnabled);
  $('sTgToken').value = '';
  $('sTgTokenHint').textContent = s.hasTelegramToken
    ? ('Đã lưu token: ' + s.telegramTokenMasked + (s.telegramFromEnv ? ' (từ Cloudflare Secret)' : ''))
    : 'Chưa có Bot Token';
  $('sTgChat').value = s.telegramChatId || '';
  $('sRegion').value = s.chototRegion || '';
  $('sDrop').value = s.minDropPercent || 5;
  $('sPin').value = '';
  $('sPinHint').textContent = s.pinFromEnv
    ? 'Mã PIN đang khóa cứng qua biến môi trường APP_PIN trên Cloudflare.'
    : (s.hasPin ? 'Đang bật khóa PIN. Nhập mã mới để đổi, hoặc nhập "tat" để tắt.' : 'Chưa đặt mã PIN.');
}

async function scanOne(itemId, silent = false) {
  const prog = $('progressBox');
  const item = state.watchlist.find((x) => x.id === itemId);
  if (!silent) {
    prog.textContent = 'Đang quét: ' + (item ? item.name : itemId) + '...';
    prog.classList.add('show');
  }
  try {
    const res = await api('/api/scan?itemId=' + encodeURIComponent(itemId), { method: 'POST' });
    if (!silent) {
      await loadAll();
      toast('Quét xong (' + (res.summary?.[0]?.found ?? 0) + ' tin khớp)');
    }
    return res;
  } finally {
    if (!silent) prog.classList.remove('show');
  }
}

$('btnScanAll').onclick = async () => {
  const active = state.watchlist.filter((x) => x.enabled);
  if (active.length === 0) return toast('Không có món nào đang bật');
  const btn = $('btnScanAll');
  const prog = $('progressBox');
  btn.disabled = true;
  prog.classList.add('show');
  let totalAlerts = 0;
  try {
    for (let i = 0; i < active.length; i += 1) {
      prog.textContent = 'Đang quét (' + (i + 1) + '/' + active.length + '): ' + active[i].name + '...';
      const r = await scanOne(active[i].id, true);
      totalAlerts += r.alertsSent || 0;
    }
    await loadAll();
    toast('Quét xong ' + active.length + ' món' + (totalAlerts ? ' · Đã báo ' + totalAlerts + ' deal Telegram' : ''));
  } catch (err) {
    toast(err.message);
  } finally {
    btn.disabled = false;
    prog.classList.remove('show');
  }
};

document.addEventListener('click', async (e) => {
  const tab = e.target.closest('[data-tab]');
  if (tab) {
    document.querySelectorAll('.tabbtn').forEach((b) => b.classList.toggle('active', b === tab));
    document.querySelectorAll('.view').forEach((v) => v.classList.remove('active'));
    $('view-' + tab.dataset.tab).classList.add('active');
    return;
  }
  const tgl = e.target.closest('[data-toggle]');
  if (tgl) {
    const id = tgl.dataset.toggle;
    state.expanded[id] = !state.expanded[id];
    renderDeals();
    return;
  }
  const flt = e.target.closest('[data-flt]');
  if (flt) {
    const [id, k] = flt.dataset.flt.split('|');
    state.filters[id] = k;
    renderDeals();
    return;
  }
  const sc = e.target.closest('[data-scan-one]');
  if (sc) {
    sc.disabled = true;
    try { await scanOne(sc.dataset.scanOne); } catch (err) { toast(err.message); } finally { sc.disabled = false; }
    return;
  }
  const ten = e.target.closest('[data-toggle-en]');
  if (ten) {
    const it = state.watchlist.find((x) => x.id === ten.dataset.toggleEn);
    if (!it) return;
    try {
      await api('/api/watchlist', { method: 'POST', body: JSON.stringify({ ...it, enabled: !it.enabled }) });
      await loadAll();
      toast(it.enabled ? 'Đã tạm tắt món săn' : 'Đã bật lại món săn');
    } catch (err) { toast(err.message); }
    return;
  }
  const ed = e.target.closest('[data-edit]');
  if (ed) {
    const it = state.watchlist.find((x) => x.id === ed.dataset.edit);
    if (!it) return;
    $('formTitle').textContent = 'Sửa món: ' + it.name;
    $('btnResetForm').style.display = 'inline-flex';
    $('fId').value = it.id;
    $('fName').value = it.name;
    $('fQuery').value = it.query;
    $('fExtra').value = (it.extraQueries || []).join(', ');
    $('fTarget').value = it.targetPrice || '';
    $('fMin').value = it.minPrice || '';
    $('fMax').value = it.maxPrice || '';
    $('fAlertCond').value = it.alertCondition || 'any';
    $('fInc').value = (it.includeKeywords || []).join(', ');
    $('fAny').value = (it.anyKeywords || []).join(', ');
    $('fExc').value = (it.excludeKeywords || []).join(', ');
    $('fEnabled').checked = it.enabled !== false;
    $('fAll2nd').checked = Boolean(it.alertAllNew2nd);
    window.scrollTo({ top: 0, behavior: 'smooth' });
    return;
  }
  const dl = e.target.closest('[data-del]');
  if (dl) {
    if (!confirm('Xóa món này khỏi danh sách săn?')) return;
    try {
      await api('/api/watchlist?id=' + encodeURIComponent(dl.dataset.del), { method: 'DELETE' });
      await loadAll();
      toast('Đã xóa món');
    } catch (err) { toast(err.message); }
  }
});

function resetForm() {
  $('formTitle').textContent = 'Thêm món cần săn';
  $('btnResetForm').style.display = 'none';
  ['fId','fName','fQuery','fExtra','fTarget','fMin','fMax','fInc','fAny','fExc'].forEach((id) => $(id).value = '');
  $('fAlertCond').value = 'any';
  $('fEnabled').checked = true;
  $('fAll2nd').checked = false;
}
$('btnResetForm').onclick = resetForm;

$('btnSaveItem').onclick = async () => {
  try {
    await api('/api/watchlist', {
      method: 'POST',
      body: JSON.stringify({
        id: $('fId').value,
        name: $('fName').value,
        query: $('fQuery').value,
        extraQueries: $('fExtra').value,
        targetPrice: $('fTarget').value,
        minPrice: $('fMin').value,
        maxPrice: $('fMax').value,
        alertCondition: $('fAlertCond').value,
        includeKeywords: $('fInc').value,
        anyKeywords: $('fAny').value,
        excludeKeywords: $('fExc').value,
        alertAllNew2nd: $('fAll2nd').checked,
        enabled: $('fEnabled').checked,
      }),
    });
    resetForm();
    await loadAll();
    toast('Đã lưu món săn');
  } catch (err) { toast(err.message); }
};

async function saveSettingsHandler() {
  try {
    const pinVal = $('sPin').value.trim();
    const payload = {
      telegramEnabled: $('sTgEnabled').checked,
      telegramChatId: $('sTgChat').value.trim(),
      chototRegion: $('sRegion').value,
      minDropPercent: Number($('sDrop').value) || 5,
    };
    if ($('sTgToken').value.trim()) payload.telegramBotToken = $('sTgToken').value.trim();
    if (pinVal) payload.appPin = pinVal.toLowerCase() === 'tat' ? '' : pinVal;
    await api('/api/config', { method: 'POST', body: JSON.stringify(payload) });
    if (pinVal) {
      state.pin = pinVal.toLowerCase() === 'tat' ? '' : pinVal;
      localStorage.setItem('deal_radar_pin', state.pin);
    }
    await loadAll();
    toast('Đã lưu cài đặt');
  } catch (err) { toast(err.message); }
}
$('btnSaveSettings').onclick = saveSettingsHandler;
$('btnSaveSettings2').onclick = saveSettingsHandler;

$('btnTestTg').onclick = async () => {
  try {
    await api('/api/telegram/test', {
      method: 'POST',
      body: JSON.stringify({
        telegramBotToken: $('sTgToken').value.trim(),
        telegramChatId: $('sTgChat').value.trim(),
      }),
    });
    toast('Đã gửi tin nhắn thử nghiệm tới Telegram!');
  } catch (err) { toast(err.message); }
};

$('btnUnlock').onclick = async () => {
  state.pin = $('pinInput').value.trim();
  localStorage.setItem('deal_radar_pin', state.pin);
  await loadAll();
};

loadAll();
</script>
</body>
</html>`;

// ============================================================================
// 8. CỔNG API & TRÌNH XỬ LÝ CHÍNH (FETCH + SCHEDULED)
// ============================================================================

function jsonResponse(data, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store',
    },
  });
}

async function handleRequest(request, env) {
  const url = new URL(request.url);
  const { pathname } = url;

  // Tài nguyên tĩnh PWA (không cần PIN để iOS tải manifest/icon)
  if (request.method === 'GET' && pathname === '/') {
    return new Response(PWA_HTML, {
      headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' },
    });
  }
  if (request.method === 'GET' && pathname === '/manifest.json') {
    return new Response(APP_MANIFEST, {
      headers: { 'Content-Type': 'application/manifest+json; charset=utf-8' },
    });
  }
  if (request.method === 'GET' && pathname === '/icon.svg') {
    return new Response(APP_ICON_SVG, {
      headers: { 'Content-Type': 'image/svg+xml; charset=utf-8', 'Cache-Control': 'public, max-age=86400' },
    });
  }
  if (request.method === 'GET' && pathname === '/api/health') {
    return jsonResponse({ ok: true, kvReady: Boolean(env?.DEAL_KV), timeVN: formatFullTimeVN() });
  }

  // Kiểm tra mã PIN cho toàn bộ cổng /api/*
  const config = await loadConfig(env);
  const secrets = getEffectiveSecrets(env, config.settings);
  if (secrets.pin) {
    const suppliedPin = request.headers.get('X-App-Pin') || '';
    if (!timingSafeEqual(suppliedPin, secrets.pin)) {
      return jsonResponse({ error: 'Mã PIN không đúng' }, 401);
    }
  }

  if (request.method === 'GET' && pathname === '/api/status') {
    const results = await kvGetJson(env?.DEAL_KV, KV_KEYS.RESULTS, { lastScanAt: '', items: {} });
    return jsonResponse({
      kvReady: Boolean(env?.DEAL_KV),
      watchlist: config.watchlist,
      results: { lastScanAt: results.lastScanAt || '', items: results.items || {} },
      settings: {
        telegramEnabled: Boolean(config.settings.telegramEnabled),
        telegramChatId: secrets.chatId,
        hasTelegramToken: Boolean(secrets.botToken),
        telegramTokenMasked: maskToken(secrets.botToken),
        telegramFromEnv: secrets.telegramFromEnv,
        minDropPercent: Number(config.settings.minDropPercent) || 5,
        chototRegion: config.settings.chototRegion || '',
        hasPin: Boolean(secrets.pin),
        pinFromEnv: secrets.pinFromEnv,
      },
    });
  }

  if (request.method === 'POST' && pathname === '/api/scan') {
    const itemId = url.searchParams.get('itemId') || '';
    const res = await scanItems(env, { onlyItemId: itemId, skipTelegram: false, maxQueries: 2 });
    return jsonResponse({ ok: true, ...res });
  }

  if (request.method === 'POST' && pathname === '/api/watchlist') {
    let body;
    try {
      body = await request.json();
    } catch {
      return jsonResponse({ error: 'Dữ liệu gửi lên không phải JSON hợp lệ' }, 400);
    }
    const existingIds = new Set(config.watchlist.map((x) => x.id));
    const check = sanitizeWatchlistItem(body, existingIds);
    if (!check.ok) return jsonResponse({ error: check.error }, 400);

    const idx = config.watchlist.findIndex((x) => x.id === check.item.id);
    if (idx >= 0) config.watchlist[idx] = check.item;
    else config.watchlist.push(check.item);

    await kvPutJson(env?.DEAL_KV, KV_KEYS.CONFIG, config);
    return jsonResponse({ ok: true, item: check.item });
  }

  if (request.method === 'DELETE' && pathname === '/api/watchlist') {
    const id = url.searchParams.get('id') || '';
    if (!id) return jsonResponse({ error: 'Thiếu mã sản phẩm cần xóa' }, 400);
    const before = config.watchlist.length;
    config.watchlist = config.watchlist.filter((x) => x.id !== id);
    if (config.watchlist.length === before) return jsonResponse({ error: 'Không tìm thấy sản phẩm' }, 404);
    await kvPutJson(env?.DEAL_KV, KV_KEYS.CONFIG, config);
    return jsonResponse({ ok: true });
  }

  if (request.method === 'POST' && pathname === '/api/config') {
    let body;
    try {
      body = await request.json();
    } catch {
      return jsonResponse({ error: 'Dữ liệu cài đặt không hợp lệ' }, 400);
    }
    const s = config.settings;
    if (typeof body.telegramEnabled === 'boolean') s.telegramEnabled = body.telegramEnabled;
    if (typeof body.telegramChatId === 'string') s.telegramChatId = body.telegramChatId.trim();
    if (typeof body.telegramBotToken === 'string' && body.telegramBotToken.trim()) {
      s.telegramBotToken = body.telegramBotToken.trim();
    }
    if (typeof body.chototRegion === 'string') s.chototRegion = body.chototRegion.trim();
    if (body.minDropPercent !== undefined) {
      const pct = Number(body.minDropPercent);
      if (!Number.isFinite(pct) || pct < 1 || pct > 90) {
        return jsonResponse({ error: 'Phần trăm giảm giá phải từ 1 đến 90' }, 400);
      }
      s.minDropPercent = pct;
    }
    if (typeof body.appPin === 'string' && !env?.APP_PIN) {
      s.appPin = body.appPin.trim();
    }
    await kvPutJson(env?.DEAL_KV, KV_KEYS.CONFIG, config);
    return jsonResponse({ ok: true });
  }

  if (request.method === 'POST' && pathname === '/api/telegram/test') {
    let body = {};
    try {
      body = await request.json();
    } catch {
      // Cho phép rỗng để dùng token đã lưu
    }
    const token = String(body.telegramBotToken || secrets.botToken || '').trim();
    const chat = String(body.telegramChatId || secrets.chatId || '').trim();
    const res = await sendTelegramMessage(
      token,
      chat,
      `✅ <b>Săn Giá PC (iPhone Worker)</b> kết nối Telegram thành công!\n🕒 ${formatFullTimeVN()}`
    );
    if (!res.ok) return jsonResponse({ error: res.error }, 400);
    return jsonResponse({ ok: true, messageId: res.messageId });
  }

  return jsonResponse({ error: 'Không tìm thấy đường dẫn' }, 404);
}

export default {
  async fetch(request, env) {
    try {
      return await handleRequest(request, env);
    } catch (err) {
      return jsonResponse({ error: `Lỗi hệ thống: ${err?.message || err}` }, 500);
    }
  },

  async scheduled(_event, env, ctx) {
    ctx.waitUntil(scanItems(env, { skipTelegram: false, maxQueries: 2 }));
  },
};

export const __test__ = {
  decodeHtmlEntities,
  decodeHtmlText,
  normalizeText,
  parseVndNumber,
  parseVozPrice,
  parseUserPrice,
  formatVnd,
  parseChototJson,
  parsePhongVuJson,
  parseGearVnHtml,
  parseTanDoanhHtml,
  parseKccShopHtml,
  parseVozPrefixMap,
  parseVozF68Rss,
  testListingMatch,
  selectDealsToAlert,
  buildTelegramDealMessage,
  sanitizeWatchlistItem,
  maskToken,
  timingSafeEqual,
  handleRequest,
  scanItems,
  DEFAULT_WATCHLIST,
};
