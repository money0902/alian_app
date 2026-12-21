import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:async';
import 'dart:convert';
import '../main.dart';
import 'package:alian_app_2_0/global.dart';
import '../services/user_sync_service.dart';
import '../services/notification_service.dart';
import '../services/preferences_service.dart';
import '../services/anniversary_service.dart';
import '../services/direct_reply_service.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  bool isLoginTab = true;

  // 登录表单
  final loginUserCtrl = TextEditingController();
  final loginPwdCtrl = TextEditingController();

  // 注册表单
  final regUserCtrl = TextEditingController();
  final regPwdCtrl = TextEditingController();
  final regPwd2Ctrl = TextEditingController();
  final regNickCtrl = TextEditingController();
  final regBirthCtrl = TextEditingController();

  // 界面状态
  bool isLoading = false;
  bool _loginPwdVisible = false;
  bool _regPwdVisible = false;
  bool _regPwd2Visible = false;
  String _gender = '女';
  String? _errorText;

  final FocusNode _loginUserFocus = FocusNode();
  final FocusNode _loginPwdFocus = FocusNode();

  @override
  void dispose() {
    loginUserCtrl.dispose();
    loginPwdCtrl.dispose();
    regUserCtrl.dispose();
    regPwdCtrl.dispose();
    regPwd2Ctrl.dispose();
    regNickCtrl.dispose();
    regBirthCtrl.dispose();
    _loginUserFocus.dispose();
    _loginPwdFocus.dispose();
    super.dispose();
  }

  void _switchTab(bool login) {
    if (isLoginTab == login) return;
    FocusScope.of(context).unfocus();
    setState(() {
      isLoginTab = login;
      _errorText = null;
    });
  }

  void _showError(String text) {
    if (!mounted) return;
    setState(() => _errorText = text);
  }

  Future<void> _login() async {
    final username = loginUserCtrl.text.trim();
    final password = loginPwdCtrl.text.trim();
    FocusScope.of(context).unfocus();

    if (username.isEmpty || password.isEmpty) {
      _showError('请输入账号和密码');
      return;
    }

    setState(() {
      isLoading = true;
      _errorText = null;
    });
    try {
      final response = await Supabase.instance.client
          .from(tableusers)
          .select()
          .eq('username', username)
          .eq('password', password)
          .maybeSingle();

      if (response != null) {
        // 保存登录状态（本地不缓存密码）
        final prefs = await SharedPreferences.getInstance();
        final safeUser = Map<String, dynamic>.from(response)
          ..remove('password');
        await prefs.setString('currentUser', json.encode(safeUser));

        final userId = response['id'].toString();
        await prefs.setString('localUserId', userId);

        // 设置全局用户ID用于数据隔离
        globalUserId = userId;

        // 拉取这个账号的云端头像 / 背景 / 音色 / 已读等设置。
        // 这些是「登录后的锦上添花」，任何一步失败都不能把已经成功的登录判成失败。
        try {
          await UserSyncService.instance.startupSync();
          // 云端偏好拉下来后要重新读进内存，否则开关 / 纪念日还是上一个账号的
          await PreferencesService.instance.warmUp();
          await NotificationService.instance.startRealtime();
          // 换号后纪念日小组件要按新账号重算；上一条通知回复如果还在排队也补发
          unawaited(AnniversaryService.instance.sync());
          unawaited(DirectReplyService.instance.flush());
        } catch (e) {
          debugPrint('登录后同步失败(不阻塞进入 App): $e');
        }

        if (!mounted) return;
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (_) => const ChatListPage()),
          (route) => false,
        );
      } else {
        _showError('账号或密码不正确');
      }
    } catch (e) {
      _showError('登录失败，请检查网络后重试');
      debugPrint('登录失败: $e');
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  Future<void> _register() async {
    final username = regUserCtrl.text.trim();
    final password = regPwdCtrl.text.trim();
    final confirm = regPwd2Ctrl.text.trim();
    final nickname = regNickCtrl.text.trim();
    final birthday = regBirthCtrl.text.trim();
    FocusScope.of(context).unfocus();

    if ([username, password, confirm, nickname].any((e) => e.isEmpty)) {
      _showError('账号、密码、昵称都要填');
      return;
    }
    if (password.length < 6) {
      _showError('密码至少 6 位');
      return;
    }
    if (password != confirm) {
      _showError('两次输入的密码不一致');
      return;
    }

    setState(() {
      isLoading = true;
      _errorText = null;
    });
    try {
      // 检查账号是否已存在
      final exists = await Supabase.instance.client
          .from(tableusers)
          .select()
          .eq('username', username)
          .maybeSingle();

      if (exists != null) {
        _showError('这个账号已经有人用了');
        return;
      }

      // 插入新用户
      await Supabase.instance.client.from(tableusers).insert({
        'username': username,
        'password': password,
        'nickname': nickname,
        'gender': _gender,
        'birthday': birthday.isNotEmpty ? birthday : null,
      });

      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('账号创建好了，用刚才的账号登录')));
      loginUserCtrl.text = username;
      loginPwdCtrl.clear();
      setState(() {
        isLoginTab = true;
        _errorText = null;
      });
    } catch (e) {
      _showError('注册失败，请稍后再试');
      debugPrint('注册失败: $e');
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  Future<void> _pickBirthday() async {
    final now = DateTime.now();
    final parsed = DateTime.tryParse(regBirthCtrl.text.trim());
    final picked = await showDatePicker(
      context: context,
      initialDate: parsed ?? DateTime(now.year - 20, 1, 1),
      firstDate: DateTime(1940, 1, 1),
      lastDate: now,
      helpText: '选择生日',
      cancelText: '取消',
      confirmText: '选好了',
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: Theme.of(context).colorScheme.copyWith(
              primary: AppColors.pinkDeep,
              surface: Colors.white,
            ),
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
    );
    if (picked == null) return;
    regBirthCtrl.text =
        '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        systemNavigationBarColor: AppColors.cream,
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: AppColors.cream,
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => FocusScope.of(context).unfocus(),
          child: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFFFFF8F4), Color(0xFFFFF2F6)],
              ),
            ),
            child: Stack(
              children: [
                _glow(
                  top: -110,
                  left: -80,
                  size: 300,
                  color: AppColors.pink.withValues(alpha: 0.20),
                ),
                _glow(
                  top: 120,
                  right: -120,
                  size: 280,
                  color: const Color(0xFFFFC7A8).withValues(alpha: 0.20),
                ),
                _glow(
                  bottom: -140,
                  left: -60,
                  size: 320,
                  color: AppColors.pinkDeep.withValues(alpha: 0.10),
                ),
                SafeArea(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      return SingleChildScrollView(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: EdgeInsets.fromLTRB(
                          22,
                          20,
                          22,
                          22 + bottomInset,
                        ),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: constraints.maxHeight - 42,
                          ),
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 430),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _buildBrand(),
                                  const SizedBox(height: 24),
                                  _buildCard(),
                                  const SizedBox(height: 18),
                                  Text(
                                    'Alian 2.4 · 只在你的手机里',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: AppColors.inkSoft.withValues(
                                        alpha: 0.8,
                                      ),
                                      letterSpacing: 1.2,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _glow({
    double? top,
    double? left,
    double? right,
    double? bottom,
    required double size,
    required Color color,
  }) {
    return Positioned(
      top: top,
      left: left,
      right: right,
      bottom: bottom,
      child: IgnorePointer(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [color, color.withValues(alpha: 0)],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBrand() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 82,
          height: 82,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white,
            border: Border.all(color: Colors.white, width: 3),
            boxShadow: [
              BoxShadow(
                color: AppColors.pinkDeep.withValues(alpha: 0.14),
                blurRadius: 26,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: ClipOval(
            child: Image.asset(
              'assets/image/alian.png',
              fit: BoxFit.cover,
              cacheWidth: 246,
              errorBuilder: (context, error, stack) => const Icon(
                Icons.favorite_rounded,
                color: AppColors.pinkDeep,
                size: 30,
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            const Text(
              'Alian',
              style: TextStyle(
                fontSize: 34,
                fontWeight: FontWeight.w600,
                color: AppColors.ink,
                letterSpacing: 6,
                height: 1,
              ),
            ),
            Container(
              width: 7,
              height: 7,
              margin: const EdgeInsets.only(left: 2, bottom: 5),
              decoration: const BoxDecoration(
                color: AppColors.pinkDeep,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        const Text(
          '爱恋 · 陪你把日子过成故事',
          style: TextStyle(
            fontSize: 13,
            color: AppColors.inkSoft,
            letterSpacing: 0.6,
          ),
        ),
      ],
    );
  }

  Widget _buildCard() {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 520),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) {
        return Opacity(
          opacity: value,
          child: Transform.translate(
            offset: Offset(0, 16 * (1 - value)),
            child: child,
          ),
        );
      },
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 24),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: Colors.white.withValues(alpha: 0.9)),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFFB57A90).withValues(alpha: 0.13),
              blurRadius: 34,
              offset: const Offset(0, 16),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildSegmentedTabs(),
            const SizedBox(height: 20),
            AnimatedSize(
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 240),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) {
                  return FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0.04, 0),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  );
                },
                child: isLoginTab ? _buildLoginForm() : _buildRegisterForm(),
              ),
            ),
            if (_errorText != null) ...[
              const SizedBox(height: 14),
              _buildError(),
            ],
            const SizedBox(height: 18),
            _buildPrimaryButton(
              label: isLoginTab ? '进入 Alian' : '创建账号',
              onTap: isLoading ? null : (isLoginTab ? _login : _register),
            ),
            const SizedBox(height: 14),
            Text(
              isLoginTab ? '还没有账号？用上面的「注册」建一个' : '已经有账号？切回「登录」',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: AppColors.inkSoft),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSegmentedTabs() {
    return Container(
      height: 46,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.creamDeep,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth / 2;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                left: isLoginTab ? 0 : width,
                top: 0,
                bottom: 0,
                width: width,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFFB57A90).withValues(alpha: 0.14),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                ),
              ),
              Row(
                children: [
                  _buildTabItem('登录', isLoginTab, () => _switchTab(true)),
                  _buildTabItem('注册', !isLoginTab, () => _switchTab(false)),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildTabItem(String label, bool active, VoidCallback onTap) {
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Center(
          child: AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 220),
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              color: active ? AppColors.pinkDeep : AppColors.inkSoft,
              letterSpacing: 1.2,
            ),
            child: Text(label),
          ),
        ),
      ),
    );
  }

  Widget _buildLoginForm() {
    return Column(
      key: const ValueKey('login-form'),
      mainAxisSize: MainAxisSize.min,
      children: [
        _field(
          controller: loginUserCtrl,
          hint: '账号',
          icon: Icons.person_outline_rounded,
          focusNode: _loginUserFocus,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.username],
          onSubmitted: (_) => _loginPwdFocus.requestFocus(),
        ),
        const SizedBox(height: 12),
        _field(
          controller: loginPwdCtrl,
          hint: '密码',
          icon: Icons.lock_outline_rounded,
          focusNode: _loginPwdFocus,
          obscureText: !_loginPwdVisible,
          textInputAction: TextInputAction.done,
          autofillHints: const [AutofillHints.password],
          onSubmitted: (_) => _login(),
          suffix: _visibilityButton(
            visible: _loginPwdVisible,
            onTap: () => setState(() => _loginPwdVisible = !_loginPwdVisible),
          ),
        ),
      ],
    );
  }

  Widget _buildRegisterForm() {
    return Column(
      key: const ValueKey('register-form'),
      mainAxisSize: MainAxisSize.min,
      children: [
        _field(
          controller: regUserCtrl,
          hint: '账号（登录用）',
          icon: Icons.person_add_alt_1_outlined,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 12),
        _field(
          controller: regNickCtrl,
          hint: '昵称（她怎么叫你）',
          icon: Icons.auto_awesome_outlined,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: 12),
        _field(
          controller: regPwdCtrl,
          hint: '密码（至少 6 位）',
          icon: Icons.lock_outline_rounded,
          obscureText: !_regPwdVisible,
          textInputAction: TextInputAction.next,
          suffix: _visibilityButton(
            visible: _regPwdVisible,
            onTap: () => setState(() => _regPwdVisible = !_regPwdVisible),
          ),
        ),
        const SizedBox(height: 12),
        _field(
          controller: regPwd2Ctrl,
          hint: '再输一次密码',
          icon: Icons.lock_reset_rounded,
          obscureText: !_regPwd2Visible,
          textInputAction: TextInputAction.done,
          suffix: _visibilityButton(
            visible: _regPwd2Visible,
            onTap: () => setState(() => _regPwd2Visible = !_regPwd2Visible),
          ),
        ),
        const SizedBox(height: 12),
        _field(
          controller: regBirthCtrl,
          hint: '生日（选填）',
          icon: Icons.cake_outlined,
          readOnly: true,
          onTap: _pickBirthday,
          suffix: const Padding(
            padding: EdgeInsets.only(right: 14),
            child: Icon(
              Icons.calendar_today_rounded,
              size: 17,
              color: AppColors.inkSoft,
            ),
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            const Padding(
              padding: EdgeInsets.only(left: 2, right: 10),
              child: Text(
                '性别',
                style: TextStyle(fontSize: 12.5, color: AppColors.inkSoft),
              ),
            ),
            for (final item in const ['女', '男', '保密']) ...[
              _genderChip(item),
              const SizedBox(width: 8),
            ],
          ],
        ),
      ],
    );
  }

  Widget _genderChip(String label) {
    final active = _gender == label;
    return GestureDetector(
      onTap: () => setState(() => _gender = label),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: active ? AppColors.pinkSoft : AppColors.cream,
          borderRadius: BorderRadius.circular(AppRadius.pill),
          border: Border.all(
            color: active ? AppColors.pink : AppColors.line,
            width: active ? 1.2 : 0.8,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: active ? FontWeight.w600 : FontWeight.w400,
            color: active ? AppColors.pinkDeep : AppColors.inkSoft,
          ),
        ),
      ),
    );
  }

  Widget _visibilityButton({
    required bool visible,
    required VoidCallback onTap,
  }) {
    return IconButton(
      onPressed: onTap,
      splashRadius: 18,
      icon: Icon(
        visible ? Icons.visibility_off_rounded : Icons.visibility_rounded,
        size: 19,
        color: AppColors.inkSoft,
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String hint,
    required IconData icon,
    FocusNode? focusNode,
    Widget? suffix,
    bool obscureText = false,
    bool readOnly = false,
    TextInputAction? textInputAction,
    Iterable<String>? autofillHints,
    VoidCallback? onTap,
    ValueChanged<String>? onSubmitted,
  }) {
    return TextFormField(
      controller: controller,
      focusNode: focusNode,
      obscureText: obscureText,
      readOnly: readOnly,
      onTap: onTap,
      textInputAction: textInputAction,
      autofillHints: autofillHints,
      onFieldSubmitted: onSubmitted,
      enableSuggestions: !obscureText,
      autocorrect: !obscureText,
      style: const TextStyle(fontSize: 14.5, color: AppColors.ink),
      cursorColor: AppColors.pinkDeep,
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft),
        filled: true,
        fillColor: AppColors.cream.withValues(alpha: 0.72),
        prefixIcon: Padding(
          padding: const EdgeInsets.only(left: 14, right: 10),
          child: Icon(icon, size: 19, color: AppColors.inkSoft),
        ),
        prefixIconConstraints: const BoxConstraints(minWidth: 0),
        suffixIcon: suffix,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 15,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          borderSide: const BorderSide(color: AppColors.line, width: 0.8),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          borderSide: const BorderSide(color: AppColors.line, width: 0.8),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          borderSide: const BorderSide(color: AppColors.pink, width: 1.3),
        ),
      ),
    );
  }

  Widget _buildError() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.pinkSoft.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.info_outline_rounded,
            size: 16,
            color: AppColors.pinkDeep,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _errorText!,
              style: const TextStyle(fontSize: 12.5, color: AppColors.pinkDeep),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPrimaryButton({
    required String label,
    required VoidCallback? onTap,
  }) {
    final enabled = onTap != null && !isLoading;
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: enabled
                ? const [AppColors.pink, AppColors.pinkDeep]
                : const [Color(0xFFFFC3D4), Color(0xFFFFAFC6)],
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
          ),
          borderRadius: BorderRadius.circular(AppRadius.pill),
          boxShadow: enabled
              ? [
                  BoxShadow(
                    color: AppColors.pinkDeep.withValues(alpha: 0.26),
                    blurRadius: 20,
                    offset: const Offset(0, 9),
                  ),
                ]
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadius.pill),
            onTap: onTap,
            child: Center(
              child: isLoading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: Colors.white,
                      ),
                    )
                  : Text(
                      label,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                        letterSpacing: 1,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
