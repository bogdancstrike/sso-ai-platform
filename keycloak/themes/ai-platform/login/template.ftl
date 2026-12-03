<#--
  AI Platform login layout (every login-flow page renders through this macro).
  Split screen: illustration panel (left, hidden on small screens) + form panel (right).
  Plain CSS, no PatternFly; works in older browsers (tested target: Firefox 73).
-->
<#import "footer.ftl" as loginFooter>
<#macro registrationLayout bodyClass="" displayInfo=false displayMessage=true displayRequiredFields=false>
<!DOCTYPE html>
<html lang="${lang}"<#if realm.internationalizationEnabled> dir="${(locale.rtl)?then('rtl','ltr')}"</#if>>
<head>
    <meta charset="utf-8">
    <meta http-equiv="Content-Type" content="text/html; charset=UTF-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1" />
    <meta name="robots" content="noindex, nofollow" />
    <meta name="color-scheme" content="dark light" />
    <#-- theme: dark by default, "light" remembered in localStorage; applied before first paint (ES5 for old browsers) -->
    <script>(function(){try{if(window.localStorage&&localStorage.getItem("aip-theme")==="light"){document.documentElement.className+=" aip-light";}}catch(e){}})();</script>
    <title>${msg("loginTitle",(realm.displayName!''))}</title>
    <link rel="icon" type="image/svg+xml" href="${url.resourcesPath}/img/logo.svg" />
    <#if properties.styles?has_content>
        <#list properties.styles?split(' ') as style>
            <link href="${url.resourcesPath}/${style}" rel="stylesheet" />
        </#list>
    </#if>
    <#if scripts??>
        <#list scripts as script>
            <script src="${script}" type="text/javascript"></script>
        </#list>
    </#if>
    <script type="module">
        import { startSessionPolling } from "${url.resourcesPath}/js/authChecker.js";
        startSessionPolling("${url.ssoLoginInOtherTabsUrl?no_esc}");
    </script>
    <#if authenticationSession??>
        <script type="module">
            import { checkAuthSession } from "${url.resourcesPath}/js/authChecker.js";
            checkAuthSession("${authenticationSession.authSessionIdHash}");
        </script>
    </#if>
</head>

<body class="aip-body ${bodyClass}" data-page-id="login-${pageId}">
<div class="aip-shell">

    <section class="aip-visual" aria-hidden="true">
        <div class="aip-visual-inner">
            <svg class="aip-rings" viewBox="0 0 480 480" width="400" height="400">
                <defs>
                    <radialGradient id="aipHalo"><stop offset="0" stop-color="#7C6CF2" stop-opacity=".22"/><stop offset="1" stop-color="#7C6CF2" stop-opacity="0"/></radialGradient>
                </defs>
                <circle cx="240" cy="240" r="210" fill="url(#aipHalo)"/>
                <g class="aip-ring aip-ring-1">
                    <circle cx="240" cy="240" r="210" fill="none" stroke="#7C6CF2" stroke-opacity=".30" stroke-width="1.2"/>
                    <circle cx="450" cy="240" r="6" fill="#7C6CF2"/>
                    <circle cx="91.5" cy="91.5" r="4.5" fill="#7C6CF2" fill-opacity=".7"/>
                </g>
                <g class="aip-ring aip-ring-2">
                    <circle cx="240" cy="240" r="160" fill="none" stroke="#7C6CF2" stroke-opacity=".42" stroke-width="1.2"/>
                    <circle cx="240" cy="80" r="5" fill="#9DB8FF"/>
                    <circle cx="353" cy="353" r="4" fill="#7C6CF2"/>
                </g>
                <g class="aip-ring aip-ring-3">
                    <circle cx="240" cy="240" r="112" fill="none" stroke="#7C6CF2" stroke-opacity=".55" stroke-width="1.2"/>
                    <circle cx="128" cy="240" r="4.5" fill="#8FE9FF"/>
                </g>
                <linearGradient id="aipMark" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#8FB3FF"/><stop offset=".55" stop-color="#7C6CF2"/><stop offset="1" stop-color="#5FE1F5"/></linearGradient>
                <#-- center: the AI Platform mark (code brackets + AI spark on an on-prem server stack) -->
                <g transform="translate(176 176) scale(2)">
                    <rect x="1" y="1" width="62" height="62" rx="15" fill="#151925" stroke="#2A3145" stroke-width="1"/>
                    <path d="M22 15 L13 25 L22 35" fill="none" stroke="url(#aipMark)" stroke-width="3.5" stroke-linecap="round" stroke-linejoin="round"/>
                    <path d="M42 15 L51 25 L42 35" fill="none" stroke="url(#aipMark)" stroke-width="3.5" stroke-linecap="round" stroke-linejoin="round"/>
                    <path class="aip-spark" d="M32 16.5 C32.8 22.6 34.4 24.2 40.5 25 C34.4 25.8 32.8 27.4 32 33.5 C31.2 27.4 29.6 25.8 23.5 25 C29.6 24.2 31.2 22.6 32 16.5 Z" fill="url(#aipMark)"/>
                    <rect x="16" y="41.5" width="32" height="7" rx="3.5" fill="none" stroke="#3A4360" stroke-width="1.3"/>
                    <rect x="16" y="51" width="32" height="7" rx="3.5" fill="none" stroke="#3A4360" stroke-width="1.3"/>
                    <circle class="aip-led" cx="21" cy="45" r="1.5" fill="#5BD6A2"/>
                    <circle class="aip-led aip-led-2" cx="21" cy="54.5" r="1.5" fill="#5BD6A2"/>
                    <path d="M27 45 H42 M27 54.5 H37" stroke="#3A4360" stroke-width="1.3" stroke-linecap="round"/>
                </g>
            </svg>
            <h2 class="aip-visual-title">AI Platform</h2>
            <p class="aip-visual-text">Code with AI agents.<br/>On your own infrastructure.</p>
        </div>
    </section>

    <main class="aip-panel">
        <button type="button" id="aip-theme" class="aip-theme-toggle" title="Switch light / dark mode" aria-label="Switch light / dark mode">
            <svg class="aip-icon-sun" viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><circle cx="12" cy="12" r="4.2"/><path d="M12 2.5v2.2M12 19.3v2.2M4.6 4.6l1.6 1.6M17.8 17.8l1.6 1.6M2.5 12h2.2M19.3 12h2.2M4.6 19.4l1.6-1.6M17.8 6.2l1.6-1.6"/></svg>
            <svg class="aip-icon-moon" viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M20.5 14.3A8.5 8.5 0 0 1 9.7 3.5a8.5 8.5 0 1 0 10.8 10.8z"/></svg>
        </button>
        <div class="aip-card">
            <div class="aip-brand">
                <img class="aip-brand-logo" src="${url.resourcesPath}/img/logo.svg" alt="" width="34" height="34"/>
                <span class="aip-brand-name">AI Platform</span>
            </div>

            <#if realm.internationalizationEnabled && locale.supported?size gt 1>
                <div class="aip-locale">
                    <#list locale.supported as l>
                        <a href="${l.url}"<#if l.label == locale.current> class="aip-locale-current"</#if>>${l.label}</a>
                    </#list>
                </div>
            </#if>

            <header class="aip-header">
                <#if !(auth?has_content && auth.showUsername() && !auth.showResetCredentials())>
                    <h1 id="kc-page-title"><#nested "header"></h1>
                    <p class="aip-subtitle">Please sign in to continue</p>
                <#else>
                    <#nested "show-username">
                    <h1 id="kc-page-title"><#nested "header"></h1>
                    <div id="kc-username" class="aip-username">
                        <span id="kc-attempted-username">${auth.attemptedUsername}</span>
                        <a id="reset-login" href="${url.loginRestartFlowUrl}">${msg("restartLoginTooltip")}</a>
                    </div>
                </#if>
                <#if displayRequiredFields>
                    <p class="aip-required"><span class="required">*</span> ${msg("requiredFields")}</p>
                </#if>
            </header>

            <#if displayMessage && message?has_content && (message.type != 'warning' || !isAppInitiatedAction??)>
                <div class="aip-alert aip-alert-${message.type}" role="alert">
                    ${kcSanitize(message.summary)?no_esc}
                </div>
            </#if>

            <#nested "form">

            <#if auth?has_content && auth.showTryAnotherWayLink()>
                <form id="kc-select-try-another-way-form" action="${url.loginAction}" method="post">
                    <input type="hidden" name="tryAnotherWay" value="on"/>
                    <a href="#" id="try-another-way" class="aip-link"
                       onclick="document.forms['kc-select-try-another-way-form'].submit();return false;">${msg("doTryAnotherWay")}</a>
                </form>
            </#if>

            <#nested "socialProviders">

            <#if displayInfo>
                <div id="kc-info" class="aip-info">
                    <#nested "info">
                </div>
            </#if>

            <@loginFooter.content/>
        </div>
        <p class="aip-legal">Protected by single sign-on</p>
    </main>
</div>
<script>
(function () {
    var btn = document.getElementById("aip-theme");
    if (!btn) { return; }
    btn.onclick = function () {
        var html = document.documentElement;
        var light = !/(^|\s)aip-light(\s|$)/.test(html.className);
        html.className = light ? (html.className + " aip-light") : html.className.replace(/(^|\s)aip-light(?=\s|$)/g, "");
        try { localStorage.setItem("aip-theme", light ? "light" : "dark"); } catch (e) {}
    };
})();
</script>
</body>
</html>
</#macro>
