/**
 * 云卷（LegadoReader-iOS）私有软件源网关 - Cloudflare Worker
 *
 * 需要在 Cloudflare Worker -> Settings -> Variables and Secrets 中配置以下 Secret（勾选加密）：
 *   1. GITHUB_TOKEN  : GitHub Fine-grained PAT（仅授予本私有仓库的 Contents: Read-only 权限）
 *   2. ACCESS_KEY    : 自定义长随机路径密钥（建议 32 位以上随机 hex，仅自己保留）
 *
 * 可选普通环境变量（不填则使用默认值）：
 *   - GITHUB_OWNER  (默认: qunquanrui-coder)
 *   - GITHUB_REPO   (默认: LegadoReader-iOS)
 *   - GITHUB_BRANCH (默认: main)
 *
 * 全能签 / 轻松签 / AltStore 私有订阅地址：
 *   - Duo 版   : https://<Worker或自定义域名>/<ACCESS_KEY>/apps-duo.json
 *   - 标准版   : https://<Worker或自定义域名>/<ACCESS_KEY>/apps.json
 *   - 私有书源 : https://<Worker或自定义域名>/<ACCESS_KEY>/sources.json
 *                （优先读取仓库 Resources/custom_sources.json，不存在时回退 Resources/default_sources.json）
 */

const ICON_REPO_PATH = "Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png";
const CUSTOM_SOURCES_REPO_PATH = "Resources/custom_sources.json";
const DEFAULT_SOURCES_REPO_PATH = "Resources/default_sources.json";
const BASE_SECURITY_HEADERS = {
  "X-Robots-Tag": "noindex, nofollow, noarchive",
  "Referrer-Policy": "no-referrer",
};

export default {
  async fetch(request, env) {
    if (request.method !== "GET" && request.method !== "HEAD") {
      return notFound();
    }

    const token = (env.GITHUB_TOKEN || "").trim();
    const accessKey = (env.ACCESS_KEY || "").trim();
    if (!token || !accessKey) {
      return new Response("Worker secrets not configured", {
        status: 500,
        headers: BASE_SECURITY_HEADERS,
      });
    }

    const owner = (env.GITHUB_OWNER || "qunquanrui-coder").trim();
    const repo = (env.GITHUB_REPO || "LegadoReader-iOS").trim();
    const branch = (env.GITHUB_BRANCH || "main").trim();

    const url = new URL(request.url);
    const segments = url.pathname.split("/").filter(Boolean);
    if (segments.length < 2) {
      return notFound();
    }

    // 1. 恒定时间校验私有路径密钥，未通过一律返回 404 不暴露任何信息
    const incomingKey = safeDecode(segments[0]);
    if (!incomingKey || !(await timingSafeEqualString(incomingKey, accessKey))) {
      return notFound();
    }

    const route = segments.slice(1);
    const keyPrefix = `${url.origin}/${encodeURIComponent(accessKey)}`;

    try {
      // 2. 软件源 JSON：/<ACCESS_KEY>/apps-duo.json 或 /<ACCESS_KEY>/apps.json
      if (route.length === 1 && (route[0] === "apps-duo.json" || route[0] === "apps.json")) {
        return await handleSourceJson(request.method, route[0], {
          owner,
          repo,
          branch,
          token,
          keyPrefix,
        });
      }

      // 3. 应用图标：/<ACCESS_KEY>/icon.png
      if (route.length === 1 && route[0] === "icon.png") {
        return await handleIcon(request.method, { owner, repo, branch, token });
      }

      // 3.5 私有书源订阅 JSON：/<ACCESS_KEY>/sources.json
      if (route.length === 1 && route[0] === "sources.json") {
        return await handlePrivateBookSources(request.method, { owner, repo, branch, token });
      }

      // 4. 私有 Release IPA 转发：/<ACCESS_KEY>/release/<tag>/<asset.ipa>
      if (route.length === 3 && route[0] === "release") {
        const tag = safeDecode(route[1]);
        const assetName = safeDecode(route[2]);
        if (!isSafeSegment(tag) || !isSafeSegment(assetName) || !assetName.endsWith(".ipa")) {
          return notFound();
        }
        return await handleReleaseAsset(request.method, tag, assetName, {
          owner,
          repo,
          token,
        });
      }

      return notFound();
    } catch (err) {
      return new Response(`Upstream error: ${err instanceof Error ? err.message : "unknown"}`, {
        status: 502,
        headers: BASE_SECURITY_HEADERS,
      });
    }
  },
};

async function handleSourceJson(method, fileName, ctx) {
  const apiUrl = `https://api.github.com/repos/${ctx.owner}/${ctx.repo}/contents/${encodeURIComponent(
    fileName
  )}?ref=${encodeURIComponent(ctx.branch)}`;

  const ghRes = await fetch(apiUrl, {
    headers: githubHeaders(ctx.token, "application/vnd.github.raw+json"),
  });

  if (!ghRes.ok) {
    return new Response("Source JSON unavailable", {
      status: ghRes.status === 404 ? 404 : 502,
      headers: BASE_SECURITY_HEADERS,
    });
  }

  const data = await ghRes.json();
  const iconProxyUrl = `${ctx.keyPrefix}/icon.png`;

  data.sourceURL = `${ctx.keyPrefix}/${fileName}`;
  data.iconURL = iconProxyUrl;
  delete data.website;

  if (Array.isArray(data.apps)) {
    for (const app of data.apps) {
      if (!app || typeof app !== "object") continue;
      app.iconURL = iconProxyUrl;
      if (typeof app.downloadURL === "string") {
        app.downloadURL = rewriteReleaseUrl(app.downloadURL, ctx.owner, ctx.repo, ctx.keyPrefix);
      }
      if (Array.isArray(app.versions)) {
        for (const ver of app.versions) {
          if (ver && typeof ver.downloadURL === "string") {
            ver.downloadURL = rewriteReleaseUrl(ver.downloadURL, ctx.owner, ctx.repo, ctx.keyPrefix);
          }
        }
      }
    }
  }

  const body = JSON.stringify(data, null, 2);
  const headers = {
    ...BASE_SECURITY_HEADERS,
    "Content-Type": "application/json; charset=utf-8",
    "Cache-Control": "private, max-age=60",
  };
  return new Response(method === "HEAD" ? null : body, { status: 200, headers });
}

async function handleIcon(method, ctx) {
  const encodedPath = ICON_REPO_PATH.split("/").map(encodeURIComponent).join("/");
  const apiUrl = `https://api.github.com/repos/${ctx.owner}/${ctx.repo}/contents/${encodedPath}?ref=${encodeURIComponent(
    ctx.branch
  )}`;

  const ghRes = await fetch(apiUrl, {
    headers: githubHeaders(ctx.token, "application/vnd.github.raw+json"),
  });

  if (!ghRes.ok) {
    return notFound();
  }

  const headers = {
    ...BASE_SECURITY_HEADERS,
    "Content-Type": "image/png",
    "Cache-Control": "private, max-age=86400",
  };
  if (method === "HEAD") {
    await ghRes.body?.cancel();
    return new Response(null, { status: 200, headers });
  }
  return new Response(ghRes.body, { status: 200, headers });
}

async function handlePrivateBookSources(method, ctx) {
  for (const repoPath of [CUSTOM_SOURCES_REPO_PATH, DEFAULT_SOURCES_REPO_PATH]) {
    const encodedPath = repoPath.split("/").map(encodeURIComponent).join("/");
    const apiUrl = `https://api.github.com/repos/${ctx.owner}/${ctx.repo}/contents/${encodedPath}?ref=${encodeURIComponent(
      ctx.branch
    )}`;
    const ghRes = await fetch(apiUrl, {
      headers: githubHeaders(ctx.token, "application/vnd.github.raw+json"),
    });
    if (ghRes.ok) {
      const headers = {
        ...BASE_SECURITY_HEADERS,
        "Content-Type": "application/json; charset=utf-8",
        "Cache-Control": "private, max-age=120",
      };
      if (method === "HEAD") {
        await ghRes.body?.cancel();
        return new Response(null, { status: 200, headers });
      }
      return new Response(ghRes.body, { status: 200, headers });
    }
    await ghRes.body?.cancel();
    if (ghRes.status !== 404) {
      return new Response("Book sources unavailable", {
        status: 502,
        headers: BASE_SECURITY_HEADERS,
      });
    }
  }
  return notFound();
}

async function handleReleaseAsset(method, tag, assetName, ctx) {
  const releaseApiUrl = `https://api.github.com/repos/${ctx.owner}/${ctx.repo}/releases/tags/${encodeURIComponent(
    tag
  )}`;
  const releaseRes = await fetch(releaseApiUrl, {
    headers: githubHeaders(ctx.token, "application/vnd.github+json"),
  });

  if (!releaseRes.ok) {
    return notFound();
  }

  const release = await releaseRes.json();
  const asset = Array.isArray(release.assets)
    ? release.assets.find((item) => item && item.name === assetName)
    : null;

  if (!asset || !asset.id) {
    return notFound();
  }

  if (method === "HEAD") {
    return new Response(null, {
      status: 200,
      headers: {
        ...BASE_SECURITY_HEADERS,
        "Content-Type": "application/octet-stream",
        "Content-Length": String(asset.size || 0),
        "Accept-Ranges": "bytes",
        "Cache-Control": "private, no-store",
      },
    });
  }

  const assetApiUrl = `https://api.github.com/repos/${ctx.owner}/${ctx.repo}/releases/assets/${asset.id}`;
  const assetRes = await fetch(assetApiUrl, {
    headers: githubHeaders(ctx.token, "application/octet-stream"),
    redirect: "manual",
  });

  const signedLocation = assetRes.headers.get("location");
  if (assetRes.status >= 300 && assetRes.status < 400 && signedLocation) {
    return new Response(null, {
      status: 302,
      headers: {
        ...BASE_SECURITY_HEADERS,
        Location: signedLocation,
        "Cache-Control": "private, no-store",
      },
    });
  }

  if (assetRes.ok) {
    return new Response(assetRes.body, {
      status: 200,
      headers: {
        ...BASE_SECURITY_HEADERS,
        "Content-Type": "application/octet-stream",
        "Content-Disposition": `attachment; filename="${assetName}"`,
        "Cache-Control": "private, no-store",
      },
    });
  }

  return new Response("Failed to fetch release asset", {
    status: 502,
    headers: BASE_SECURITY_HEADERS,
  });
}

function rewriteReleaseUrl(rawUrl, owner, repo, keyPrefix) {
  try {
    const parsed = new URL(rawUrl);
    if (parsed.hostname.toLowerCase() !== "github.com") {
      return rawUrl;
    }
    const parts = parsed.pathname.split("/").filter(Boolean);
    if (
      parts.length === 6 &&
      parts[0].toLowerCase() === owner.toLowerCase() &&
      parts[1].toLowerCase() === repo.toLowerCase() &&
      parts[2] === "releases" &&
      parts[3] === "download"
    ) {
      const tag = encodeURIComponent(safeDecode(parts[4]) || parts[4]);
      const asset = encodeURIComponent(safeDecode(parts[5]) || parts[5]);
      return `${keyPrefix}/release/${tag}/${asset}`;
    }
  } catch (_) {
    // 保留原值
  }
  return rawUrl;
}

function githubHeaders(token, accept) {
  return {
    Authorization: `Bearer ${token}`,
    Accept: accept,
    "X-GitHub-Api-Version": "2022-11-28",
    "User-Agent": "Yunjuan-Private-Source-Gateway/1.0",
  };
}

async function timingSafeEqualString(a, b) {
  const encoder = new TextEncoder();
  const [hashA, hashB] = await Promise.all([
    crypto.subtle.digest("SHA-256", encoder.encode(a)),
    crypto.subtle.digest("SHA-256", encoder.encode(b)),
  ]);
  return crypto.subtle.timingSafeEqual(hashA, hashB);
}

function safeDecode(value) {
  try {
    return decodeURIComponent(value);
  } catch (_) {
    return "";
  }
}

function isSafeSegment(value) {
  return Boolean(value) && !value.includes("/") && !value.includes("\\") && !value.includes("..");
}

function notFound() {
  return new Response("Not Found", {
    status: 404,
    headers: BASE_SECURITY_HEADERS,
  });
}
