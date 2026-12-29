// OpenBean Official Website Interactivity — Bilingual (EN / 简体中文), Light/Dark, Hardware Stage, Loop & Radar

const I18N = {
  en: {
    page_title: "OpenBean — Wear it all day. Remember everything.",
    nav_highlights: "Overview", nav_loop: "All Day", nav_hardware: "Design",
    nav_apps: "Apps", nav_privacy: "Privacy", nav_agents: "Assistant", nav_faq: "FAQ", nav_download: "Download",
    hero_eyebrow: "OpenBean for Mac & iPhone",
    hero_h1_1: "Wear it all day.", hero_h1_2: "Remember everything.",
    hero_sub: "A quiet companion for everything you hear, say, and think — private by design, effortless from morning to night.",
    hero_cta_mac: "Download for Mac", hero_cta_ios: "Join iOS Beta",
    hero_meta: "Free for Mac and iPhone · ", hero_notes: "What’s new",
    st_ready: "Ready · 86%", st_recording: "Recording · 04:12", st_syncing: "In case · Syncing",
    hl_kicker: "Overview", hl_title: "Quietly capable.",
    hl_sub: "Every detail is shaped to disappear into your day — until the moment you need it.",
    b1_badge: "Today", b1_title: "Your day, ready before you open it.",
    b1_desc: "Drop it back in the case and your conversations become a Monday–Sunday timeline, a daily reflection, marked moments with smart pre-roll, and inline playback.",
    todo_1: "Send draft slides to Maya after lunch",
    todo_2: "Write down the walk-home idea about packaging",
    todo_3: "Revisit the moment I marked at 2:22 PM",
    wd_1: "M", wd_2: "T", wd_3: "W", wd_4: "T", wd_5: "F", wd_6: "S", wd_7: "S",
    alt_today_light: "OpenBean Today screen in light appearance",
    alt_today_dark: "OpenBean Today screen in dark appearance",
    alt_memories: "OpenBean Memories timeline",
    alt_bean: "OpenBean device overview",
    b2_badge: "Mac Microphone", b2_title: "A quiet microphone for every Mac app.",
    b2_desc: "Select OpenBean Microphone in Doubao, WeType, Zoom, or System Settings. It streams automatically whenever an app listens — and never clutters your recordings.",
    mic_name: "OpenBean Microphone", mic_ready: "Ready", mic_sub: "Always ready · Auto-streams on demand",
    mic_gain: "Gain", mic_app_1: "Doubao", mic_app_2: "WeType", mic_app_3: "Zoom", mic_app_4: "System Input",
    b3_badge: "iPhone", b3_title: "Always within reach.",
    b3_desc: "Glanceable status on your Lock Screen, one-press start, quiet background sync, and automatic cleanup of accidental pauses.",
    b4_badge: "Hardware", b4_title: "At a glance. Down to the hour.",
    b4_desc: "Separate rings for the bean and its case, remaining hours you can trust, a warm proximity finder, and automatic finish matching.",
    hw_r1_t: "Bean", hw_r1_s: "~18h left", hw_r2_t: "Case", hw_r2_s: "Ready",
    b5_badge: "Private Intelligence", b5_title: "Understands you. On your device.",
    b5_desc: "Switchable on-device speech models, offline speaker separation, AI polished drafts, and summaries powered by Apple Intelligence or your local LLM — all private by default.",
    ai_offline: "On-device · Offline", ai_speaker: "My voice",
    ai_quote: "“Keep the blue calm, and save the red only for recording.”",
    ch_1: "3 offline speech models", ch_4: "Speaker separation", ch_5: "AI polished draft", ch_6: "Live captions",
    loop_kicker: "All Day", loop_title: 'Take it out. Press once. <span class="mute">Put it back.</span>',
    loop_sub: "Made so you never have to think about managing a recorder.",
    l1_t: "Wear it and forget it", l1_d: "It reconnects the moment it leaves the case, quietly checking battery and hours left so it’s always ready when a moment matters.",
    l2_t: "Capture the moment. Mark what matters.", l2_d: "One press starts recording. A quick double-tap drops a marker that jumps right to the start of what was said. Turn on on-demand word-by-word captions and jot timestamped notes anytime — without ever stopping the tape.",
    l3_t: "Dock to let your day organize itself", l3_d: "Setting it back in its case quietly brings your recordings over, transcribes them offline, folds away silence, and prepares today’s summary.",
    l1_cap: "Connected · Ready · About 18 hours left",
    l2_cap: "Recording · Live text and notes ready",
    l3_cap: "In case · Organizing 2 of 3 moments",
    hw_kicker: "Design", hw_title: 'Two finishes. <span class="mute">One unmistakable feeling.</span>',
    hw_sub: "OpenBean mirrors the color you actually wear — Obsidian Black or Pearl White — down to the glow of its charging case.",
    hw_finish_t: "Obsidian Black & Pearl White", hw_finish_d: "Minimal, calm, and completely free of clutter. Watch it respond softly as you record or dock.",
    finish_black: "Obsidian", finish_white: "Pearl",
    hw_m1: "Bean · About 18 hours left", hw_m2: "Case · Ready to recharge", hw_m3_val: "2 finishes", hw_m3: "Matched automatically",
    radar_t: "Find it in seconds.", radar_d: "Gentle proximity rings guide you closer when the bean slips into a coat pocket, desk drawer, or sofa cushion.",
    radar_readout: "Right nearby · Within arm’s reach", radar_tag: "Proximity Finder",
    apps_kicker: "Mac & iPhone", apps_title: 'One calm space <span class="mute">on every screen.</span>',
    apps_sub: "Generous white space, effortless legibility, cool blue controls, and a single warm red reserved strictly for recording.",
    s1_t: "Today", s1_s: "Light", s2_t: "Today", s2_s: "Dark", s3_t: "Memories", s3_s: "Timeline", s4_t: "Your Bean", s4_s: "At a glance",
    m1_t: "Quiet in the menu bar", m1_d: "One click shows battery, connection, and sync status. Recording controls appear only while you’re actually recording — staying completely quiet when used as a Mac mic.",
    m2_t: "Dedicated Record workspace", m2_d: "A calm space for starting recordings, turning on on-demand word-by-word offline captions, and dropping timestamped field notes.",
    m3_t: "Read, polish, and name speakers", m3_d: "Tap any line to play with smart pre-roll, separate and rename speakers offline, and turn raw transcripts into a clean AI polished draft.",
    m4_t: "Always-ready Mac microphone", m4_d: "Select OpenBean Microphone in Doubao, WeType, Zoom, or any voice app. Always ready, zero manual toggles, and temporary clips clean up automatically.",
    priv_kicker: "Privacy", priv_title: 'What you say <span class="mute">stays with you.</span>',
    priv_sub: "Private by default. No accounts, no tracking, no distant cloud listening in.",
    pf_1_t: "Your Bean", pf_1: "Captures your day",
    pf_2_t: "Direct Link", pf_2: "Private & encrypted",
    pf_3_t: "Your Device", pf_3_d: "Transcribed offline",
    pf_4_t: "Your Choice", pf_4_d: "Optional extras",
    pp1_t: "No account. No tracking.", pp1_d: "Open the app and begin. Nothing you record is collected, analyzed, or sold — ever.",
    pp2_t: "Nothing deleted by mistake.", pp2_d: "Recordings leave your hardware only after a complete copy is safely stored on your device — and only when you say so.",
    pp3_t: "You hold the keys.", pp3_d: "Use Apple Intelligence out of the box, auto-detected local models like Ollama or LM Studio, or your own cloud API — every outside connection stays off until you turn it on.",
    ag_kicker: "Personal Assistant", ag_title: 'Your memories, ready for <span style="color:#7b8ba6;">your favorite assistant.</span>',
    ag_desc: "On Mac, OpenBean can quietly share read-only access with your personal assistant — so you can ask about last week’s conversations, pull up a forgotten idea, or summarize a long afternoon without lifting a finger.",
    ag_p1: "“What did I mark during Thursday’s walk?”",
    ag_p2: "“Summarize the decisions from this afternoon.”",
    ag_p3: "“Find the note about changing the cover color.”",
    ag_box_t: "Read-only by promise.",
    ag_box_d: "It never connects to the internet on its own, never alters your recordings, and never reveals full transcripts unless you explicitly allow it in Settings.",
    ag_c1: "List moments", ag_c2: "Read today’s note", ag_c3: "Search your voice",
    faq_kicker: "FAQ", faq_title: "Good to know.",
    q1: "What do I need to get started?",
    a1: "A compatible wearable clip-on recorder, plus a recent Mac or iPhone. OpenBean takes care of the rest in under two minutes.",
    q2: "How much does it cost?",
    a2: "OpenBean is completely free. Download it for Mac or join the iPhone beta whenever you’re ready.",
    q3: "Can I explore before I have the hardware?",
    a3: "Yes. Choose “Explore with sample data” on the welcome screen to walk through realistic days, daily summaries, marked moments, and hardware controls in a private preview space.",
    q4: "Does my audio ever leave my device?",
    a4: "Never by default. Transcription runs offline right on your Mac or iPhone. Any external assistant or cloud destination stays completely off unless you deliberately set it up.",
    q5: "Can I use it with both my Mac and my iPhone?",
    a5: "The recorder talks to one device at a time. Pause OpenBean on your Mac when heading out with your iPhone, and hand it right back when you return to your desk. Each device keeps its own private library.",
    q6: "Is my data safe if I remove a recording from the hardware?",
    a6: "No recording is ever erased prematurely. OpenBean clears space only after verifying that a complete copy is safely stored on your device — and only when you ask or turn on automatic cleanup.",
    q7: "Can I use it as a microphone for Mac voice apps?",
    a7: "Yes. Once you install the built-in OpenBean Microphone driver on Mac, simply select OpenBean Microphone in System Settings or inside Doubao, WeType, Zoom, or any voice app. It starts streaming automatically when an app listens and cleans up temporary clips without saving them to Today or Memories.",
    q8: "Can I switch speech models for accents, languages, or multi-speaker meetings?",
    a8: "Yes. OpenBean includes fast SenseVoice by default, plus optional FireRedASR2-CTC for accented Mandarin and noisy rooms and Whisper Large-v3-Turbo for 99 languages — all running offline on your device. Turn on speaker separation to tag Me, Speaker 1, Speaker 2, rename anyone with a click, and generate AI polished drafts or long-recording summaries with Apple Intelligence or local models like Ollama and LM Studio.",
    dl_kicker: "Get Started", dl_title: "Make it part of your day.", dl_sub: "Free, private, and ready in less than two minutes.",
    st1_t: "Install OpenBean", st1_d: "Get it on your Mac, or join the iPhone beta.",
    st2_t: "Take it out", st2_d: "Open the app and allow access. Your bean connects quietly on its own.",
    st3_t: "Go live your day", st3_d: "Press to remember. Put it back in its case to let everything fall into place.",
    dl_mac_badge: "Mac", dl_mac_t: "OpenBean for Mac",
    dl_mac_d: "A quiet menu bar companion with switchable offline speech models, speaker separation, AI polished drafts, a system Mac microphone, and read-only assistant access.",
    dl_mac_btn: "Download for Mac", dl_mac_meta: "v0.7.4 · Apple silicon · Free",
    dl_ios_badge: "iPhone · Beta", dl_ios_t: "OpenBean for iPhone",
    dl_ios_d: "Your pocket companion for all-day capture, Lock Screen progress, quiet background sync, proximity finding, and a built-in sample preview.",
    dl_ios_btn: "Join iOS Beta", dl_ios_meta: "Public Beta · Free",
    f_releases: "What’s new", f_guide: "User Guide", f_privacy: "Privacy Policy", f_source: "Open Source", f_license: "License",
    f_disc: "© 2026 OpenBean. Designed to remember your day — quietly and privately."
  },
  zh: {
    page_title: "OpenBean — 戴上一整天，什么都记得住。",
    nav_highlights: "概览", nav_loop: "全天体验", nav_hardware: "硬件",
    nav_apps: "双端", nav_privacy: "隐私", nav_agents: "个人助手", nav_faq: "问答", nav_download: "下载",
    hero_eyebrow: "OpenBean · Mac 与 iPhone",
    hero_h1_1: "戴上一整天，", hero_h1_2: "什么都记得住。",
    hero_sub: "安静陪你记录听见的、说过的、闪过的每一个念头。一切只留在你的设备上，从早到晚，毫不费力。",
    hero_cta_mac: "下载 Mac 版", hero_cta_ios: "加入 iPhone 公测",
    hero_meta: "Mac 与 iPhone 免费使用 · ", hero_notes: "更新说明",
    st_ready: "就绪 · 86%", st_recording: "记录中 · 04:12", st_syncing: "在仓内 · 同步中",
    hl_kicker: "概览", hl_title: "安静，却样样到位。",
    hl_sub: "每一处细节都学会隐藏自己，只在你需要的那一刻刚刚好出现。",
    b1_badge: "今天", b1_title: "打开之前，这一天已经替你理好了。",
    b1_desc: "放回充电仓，零散的对话会自动沉淀成周一至周日的清晰日程、当日小结、带智能预卷的标记时刻与内联回放。",
    todo_1: "午饭后把初稿发给林岚",
    todo_2: "记下散步时想到的包装细节",
    todo_3: "回听下午 2:22 标记的那一段",
    wd_1: "一", wd_2: "二", wd_3: "三", wd_4: "四", wd_5: "五", wd_6: "六", wd_7: "日",
    alt_today_light: "OpenBean 浅色模式「今天」界面",
    alt_today_dark: "OpenBean 深色模式「今天」界面",
    alt_memories: "OpenBean「记忆」时间线界面",
    alt_bean: "OpenBean 硬件设备概览界面",
    b2_badge: "Mac 麦克风", b2_title: "选好即用，每个语音应用都能听见。",
    b2_desc: "在豆包输入法、微信输入法、Zoom 或系统声音输入里选择 OpenBean 麦克风。有应用调用就自动收音，安静、不打扰，也不会混入日常记录。",
    mic_name: "OpenBean 麦克风", mic_ready: "已就绪", mic_sub: "随时待命 · 有应用调用即自动收音",
    mic_gain: "麦克风增益", mic_app_1: "豆包输入法", mic_app_2: "微信输入法", mic_app_3: "Zoom", mic_app_4: "系统输入",
    b3_badge: "iPhone", b3_title: "装进口袋，随时接住灵感。",
    b3_desc: "锁屏实时进度、一按即录、后台静默同步，就连误触留下的空白片段也会替你悄悄折起。",
    b4_badge: "硬件", b4_title: "电量还剩几小时，一眼便知。",
    b4_desc: "机身与充电仓各自成环，估算剩余可用时长，贴心的近场寻找，还能自动匹配你的配色。",
    hw_r1_t: "机身", hw_r1_s: "约 18 小时", hw_r2_t: "充电仓", hw_r2_s: "随时补电",
    b5_badge: "私密智能", b5_title: "懂你说的每一句话，就在本机。",
    b5_desc: "可切换本机离线语音模型、离线说话人区分、AI 成稿整理，以及开箱即用的 Apple 智能与本地大模型摘要，一切默认只留在你的设备上。",
    ai_offline: "本机离线", ai_speaker: "我的声音",
    ai_quote: "「蓝色保持克制，把红色只留给正在记录的那一刻。」",
    ch_1: "3 款离线语音模型", ch_4: "说话人区分", ch_5: "AI 成稿整理", ch_6: "逐字实时字幕",
    loop_kicker: "全天体验", loop_title: '取出就戴，按一下就录，<span class="mute">放回就理。</span>',
    loop_sub: "好用到你几乎会忘记，自己正戴着一台录音设备。",
    l1_t: "取出即戴，轻若无物", l1_d: "离开充电仓便悄然连上，默默确认电量与剩余时长。真正重要的时刻到来时，它早已准备好。",
    l2_t: "按下记录，双击留住重点", l2_d: "轻按一下开始记录，双击即可打下标记，回听时自动从那句话的开头响起。在独立「录音」空间按需开启本地逐字字幕与时间戳速记，丝毫不打断录制。",
    l3_t: "放回充电仓，一切自动归位", l3_d: "放回仓内，录音会自动传回、离线转成文字、折叠掉误触静音，并把这一天整理成一份安静的小结。",
    l1_cap: "已连接 · 随时可用 · 约剩 18 小时",
    l2_cap: "记录中 · 可随时查看文字与速记",
    l3_cap: "在仓内 · 正在整理 2 / 3 段记录",
    hw_kicker: "硬件", hw_title: '两种质感，<span class="mute">一样合手。</span>',
    hw_sub: "自动呼应你手中的那一款——曜石黑或珍珠白，连同充电仓的光影都如出一辙。",
    hw_finish_t: "曜石黑与珍珠白", hw_finish_d: "克制、干净，没有一丝多余元素。开始记录或放回仓内时，光晕会随之轻柔呼吸。",
    finish_black: "曜石黑", finish_white: "珍珠白",
    hw_m1: "机身 · 约剩 18 小时", hw_m2: "充电仓 · 随时补电", hw_m3_val: "2 种配色", hw_m3: "自动匹配机身",
    radar_t: "找不到？很快就能找到。", radar_d: "如果它滑进了外套口袋、书桌抽屉或沙发缝里，一圈圈柔和的感应波纹会带你慢慢靠近。",
    radar_readout: "就在手边 · 触手可及", radar_tag: "近场寻找",
    apps_kicker: "Mac 与 iPhone", apps_title: '同一份安静秩序，<span class="mute">贯穿每一块屏幕。</span>',
    apps_sub: "克制的留白、清晰易读的字体、沉静的蓝，以及一抹只属于录音状态的红。",
    s1_t: "今天", s1_s: "浅色", s2_t: "今天", s2_s: "深色", s3_t: "回忆", s3_s: "时间线", s4_t: "你的豆子", s4_s: "一览",
    m1_t: "安静候在菜单栏", m1_d: "轻轻一点，电量、连接与同步状态尽在眼前；仅在真实录音时显现录音条，用作麦克风时保持彻底静默。",
    m2_t: "独立「录音」工作台", m2_d: "一键开始或停止录音，按需开启双通道本地离线逐字字幕，随时记下带时间戳的现场速记。",
    m3_t: "像读文章一样回听与成稿", m3_d: "点击任意句子自然回放，离线区分并一键改名说话人，还能将原始转写整理为清晰易读的 AI 成稿。",
    m4_t: "随调随用的 Mac 麦克风", m4_d: "在豆包、微信输入法、Zoom 与所有语音应用中直接选作输入源，无需手动开关，临时音频自动清理。",
    priv_kicker: "隐私", priv_title: '你说过的话，<span class="mute">只留在你身边。</span>',
    priv_sub: "默认完全私密。无需账号，没有追踪，也没有任何远端云服务在聆听。",
    pf_1_t: "你的录音豆", pf_1: "记录你的一天",
    pf_2_t: "直连传输", pf_2: "点对点加密",
    pf_3_t: "你的设备", pf_3_d: "本机离线整理",
    pf_4_t: "由你决定", pf_4_d: "可选扩展",
    pp1_t: "无账号，无追踪。", pp1_d: "打开即可开始。你记录下的任何声音，都不会被收集、分析或上传。",
    pp2_t: "确认无误，才会清理。", pp2_d: "只有当完整副本已稳妥保存在本机、且你明确允许时，硬件上的记录才会被清理。",
    pp3_t: "一切主动权，归你。", pp3_d: "Mac 端开箱即可用 Apple 智能，也能自动接入本机 Ollama / LM Studio 或自备云端 API；所有对外连接默认关闭，只有你亲自开启才会生效。",
    ag_kicker: "个人助手", ag_title: '你的一天，也可以读给<span style="color:#7b8ba6;">你的个人助手</span>听。',
    ag_desc: "在 Mac 上，OpenBean 可以安静地向你的个人助手开放只读视图——随口问一句上周聊过什么、找回一个差点忘掉的念头，或是理清一个漫长的下午。",
    ag_p1: "「我周四散步时标记了什么？」",
    ag_p2: "「帮我总结今天下午做下的决定。」",
    ag_p3: "「找一下那条关于封面配色的想法。」",
    ag_box_t: "只读，是最基本的承诺。",
    ag_box_d: "它不会自行联网，不会修改或删除你的记录，除非你在设置里亲手授权，否则连原始全文也保持隐藏。",
    ag_c1: "浏览记录", ag_c2: "阅读小结", ag_c3: "检索对话",
    faq_kicker: "问答", faq_title: "你可能想了解。",
    q1: "开始使用需要什么？",
    a1: "一颗兼容的随身领夹录音豆，以及一台较新的 Mac 或 iPhone。剩下的事，不到两分钟就能准备好。",
    q2: "费用是多少？",
    a2: "OpenBean 完全免费。随时下载 Mac 版，或加入 iPhone 公测开始体验。",
    q3: "手头暂时没有硬件，可以先体验吗？",
    a3: "当然可以。在欢迎页轻点「用示例数据体验」，就能在完全独立的预览空间里，逛一遍真实的日程、小结、标记时刻与硬件控制。",
    q4: "我的录音会离开本机吗？",
    a4: "默认不会。文字整理完全在你的 Mac 或 iPhone 本地离线完成。任何外部助手或云端目标都默认关闭，只有你亲自开启才会启用。",
    q5: "可以同时在 Mac 和 iPhone 上使用吗？",
    a5: "录音豆同一时间只连接一台设备。出门带 iPhone 时先退出 Mac 版，回到桌前再交回给 Mac。两台设备各自保管一份私密录音库。",
    q6: "清理硬件上的录音，会弄丢内容吗？",
    a6: "不会。只有当 OpenBean 核实本机已经稳妥保存了完整副本、并且是你亲自确认或开启自动清理后，才会腾出硬件空间。",
    q7: "可以把它当作 Mac 语音输入法或会议的麦克风吗？",
    a7: "可以。在 Mac 版「麦克风」页安装驱动后，只需在系统声音输入或豆包输入法、微信输入法、Zoom 等应用中选择 OpenBean Microphone。有应用调用时就会自动收音，结束后自动清理临时音频，不会混入「今天」与「记忆」。",
    q8: "口音较重、多语种或多人会议时，可以切换更准的模型并区分说话人吗？",
    a8: "可以。OpenBean 默认内置轻快的 SenseVoice，并支持按需切换擅长口音与嘈杂会议的 FireRedASR2-CTC，以及支持 99 种语言的 Whisper Large-v3-Turbo，全部本机离线运行。开启「区分说话人」可自动标注「我」「说话人 1」「说话人 2」并支持点击改名，长录音还可搭配 Apple 智能或 Ollama / LM Studio 稳定完成分段摘要与 AI 成稿。",
    dl_kicker: "开始使用", dl_title: "让它成为你日常的一部分。", dl_sub: "免费、私密，不到两分钟就能开始。",
    st1_t: "安装 OpenBean", st1_d: "在 Mac 上安装，或加入 iPhone 公测。",
    st2_t: "取出录音豆", st2_d: "打开应用并允许连接，它会自己安静地找到彼此。",
    st3_t: "安心过你的一天", st3_d: "按一下，留住此刻。放回充电仓，一切自然归位。",
    dl_mac_badge: "Mac", dl_mac_t: "OpenBean Mac 版",
    dl_mac_d: "静候在菜单栏的全天候伴侣：可切换本机离线语音模型、说话人区分、AI 成稿、系统级 Mac 麦克风，以及只读的个人助手视图。",
    dl_mac_btn: "下载 Mac 版", dl_mac_meta: "v0.7.4 · Apple 芯片 · 免费",
    dl_ios_badge: "iPhone · 公测", dl_ios_t: "OpenBean iPhone 版",
    dl_ios_d: "装进口袋的全天记录伴侣。锁屏实时进度、后台静默同步、近场寻找，还内置了示例体验模式。",
    dl_ios_btn: "加入 iPhone 公测", dl_ios_meta: "公开测试 · 免费",
    f_releases: "更新说明", f_guide: "使用指南", f_privacy: "隐私政策", f_source: "开源代码", f_license: "许可协议",
    f_disc: "© 2026 OpenBean. 安静、私密地记住你的每一天。"
  }
};

let currentLang = localStorage.getItem("ob_lang") || (navigator.language?.toLowerCase().startsWith("zh") ? "zh" : "en");
let heroFinish = "black";
let heroState = "ready";
let studioFinish = "black";

function applyLang(lang) {
  currentLang = lang;
  localStorage.setItem("ob_lang", lang);
  document.documentElement.lang = lang === "zh" ? "zh-Hans" : "en";
  const dict = I18N[lang];
  if (dict.page_title) document.title = dict.page_title;
  document.querySelectorAll("[data-i18n]").forEach((el) => {
    const key = el.getAttribute("data-i18n");
    if (dict[key] !== undefined) el.innerHTML = dict[key];
  });
  document.querySelectorAll("[data-img-en][data-img-zh]").forEach((img) => {
    const nextSrc = lang === "zh" ? img.getAttribute("data-img-zh") : img.getAttribute("data-img-en");
    if (nextSrc && img.getAttribute("src") !== nextSrc) img.setAttribute("src", nextSrc);
  });
  document.querySelectorAll("[data-alt-key]").forEach((img) => {
    const key = img.getAttribute("data-alt-key");
    if (dict[key]) img.setAttribute("alt", dict[key]);
  });
  const btn = document.getElementById("langToggle");
  if (btn) btn.textContent = lang === "zh" ? "EN" : "中文";
  updateLoopCaption();
  updateHeroVisual();
}

function updateHeroVisual() {
  const vis = document.getElementById("heroVisual");
  const img = document.getElementById("heroImg");
  if (!vis || !img) return;
  vis.className = `hw-stage-visual state-${heroState} finish-${heroFinish}`;
  if (heroState === "syncing") {
    img.src = heroFinish === "white" ? "/assets/bean-white-docked.png" : "/assets/bean-black-docked.png";
  } else {
    img.src = heroFinish === "white" ? "/assets/bean-white-solo.png" : "/assets/bean-black-solo.png";
  }
  img.alt = heroFinish === "white"
    ? (currentLang === "zh" ? "珍珠白 OpenBean 录音豆" : "OpenBean recorder in Pearl White")
    : (currentLang === "zh" ? "曜石黑 OpenBean 录音豆" : "OpenBean recorder in Obsidian Black");
}

let activeLoop = "wear";
function updateLoopCaption() {
  const img = document.getElementById("loopImg");
  const dot = document.getElementById("loopDot");
  const text = document.getElementById("loopText");
  if (!img || !dot || !text) return;
  const dict = I18N[currentLang];
  if (activeLoop === "wear") {
    img.src = "/assets/bean-black-solo.png";
    dot.className = "seg-dot sage";
    text.textContent = dict.l1_cap;
  } else if (activeLoop === "record") {
    img.src = "/assets/bean-black-solo.png";
    dot.className = "seg-dot signal";
    text.textContent = dict.l2_cap;
  } else {
    img.src = "/assets/bean-black-docked.png";
    dot.className = "seg-dot accent";
    text.textContent = dict.l3_cap;
  }
}

function initTheme() {
  const saved = localStorage.getItem("ob_theme");
  if (saved === "dark" || saved === "light") document.documentElement.classList.add(saved);
  const btn = document.getElementById("themeToggle");
  btn?.addEventListener("click", () => {
    const isDark = document.documentElement.classList.contains("dark") ||
      (!document.documentElement.classList.contains("light") && matchMedia("(prefers-color-scheme: dark)").matches);
    document.documentElement.classList.remove("dark", "light");
    const next = isDark ? "light" : "dark";
    document.documentElement.classList.add(next);
    localStorage.setItem("ob_theme", next);
  });
}

document.addEventListener("DOMContentLoaded", () => {
  initTheme();
  applyLang(currentLang);

  document.getElementById("langToggle")?.addEventListener("click", () => {
    applyLang(currentLang === "zh" ? "en" : "zh");
  });

  // Sticky nav over hero transition
  const nav = document.getElementById("siteNav");
  const hero = document.querySelector(".hero-stage");
  if (nav && hero) {
    const onScroll = () => {
      const rect = hero.getBoundingClientRect();
      nav.classList.toggle("over-hero", rect.bottom > 70);
    };
    window.addEventListener("scroll", onScroll, { passive: true });
    onScroll();
  }

  // Reveal choreography
  const io = new IntersectionObserver((entries) => {
    for (const e of entries) {
      if (e.isIntersecting) {
        e.target.classList.add("in");
        io.unobserve(e.target);
      }
    }
  }, { threshold: 0.12 });
  document.querySelectorAll(".reveal").forEach((el) => io.observe(el));

  // Hero controls
  document.querySelectorAll("[data-hero-state]").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll("[data-hero-state]").forEach((b) => b.classList.remove("active"));
      btn.classList.add("active");
      heroState = btn.getAttribute("data-hero-state");
      updateHeroVisual();
    });
  });
  document.querySelectorAll("[data-hero-finish]").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll("[data-hero-finish]").forEach((b) => b.classList.remove("active"));
      btn.classList.add("active");
      heroFinish = btn.getAttribute("data-hero-finish");
      updateHeroVisual();
    });
  });

  // Interactive Today checkboxes
  document.querySelectorAll(".todo-item").forEach((item) => {
    item.addEventListener("click", () => item.classList.toggle("done"));
  });

  // Interactive microphone gain slider
  const gainSlider = document.getElementById("micGainSlider");
  const gainVal = document.getElementById("micGainVal");
  if (gainSlider && gainVal) {
    const syncGain = () => {
      const v = Number(gainSlider.value);
      const pct = ((v - 1.0) / 2.0) * 100;
      gainSlider.style.setProperty("--pct", `${pct}%`);
      gainVal.textContent = `${v.toFixed(1)}×`;
    };
    gainSlider.addEventListener("input", syncGain);
    syncGain();
  }

  // All-day loop tabs
  document.querySelectorAll("[data-loop]").forEach((tab) => {
    tab.addEventListener("click", () => {
      document.querySelectorAll("[data-loop]").forEach((t) => t.classList.remove("active"));
      tab.classList.add("active");
      activeLoop = tab.getAttribute("data-loop");
      updateLoopCaption();
    });
  });

  // Hardware finish toggle
  document.querySelectorAll("[data-studio-finish]").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll("[data-studio-finish]").forEach((b) => b.classList.remove("active"));
      btn.classList.add("active");
      studioFinish = btn.getAttribute("data-studio-finish");
      const solo = document.getElementById("studioSolo");
      const cs = document.getElementById("studioCase");
      const radar = document.getElementById("radarBean");
      if (solo) solo.src = studioFinish === "white" ? "/assets/bean-white-solo.png" : "/assets/bean-black-solo.png";
      if (cs) cs.src = studioFinish === "white" ? "/assets/bean-white-case.png" : "/assets/bean-black-case.png";
      if (radar) radar.src = studioFinish === "white" ? "/assets/bean-white-solo.png" : "/assets/bean-black-solo.png";
    });
  });
});
