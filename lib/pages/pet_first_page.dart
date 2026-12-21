import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'pet_main_page.dart';
import 'package:alian_app_2_0/global.dart';

class PetFirstPage extends StatefulWidget {
  // 这里我们接收从登录页传过来的用户ID
  final String userId;
  const PetFirstPage({super.key, required this.userId});

  @override
  State<PetFirstPage> createState() => _PetFirstPageState();
}

class _PetFirstPageState extends State<PetFirstPage> {
  String? selectedChar;
  String? selectedPet;
  bool isLoading = false;

  final List<String> chars = ['言伶', '沈颜', '陈斯年', '谢意', '白昇', '司木楠', '莉莉'];
  final List<String> pets = ['小狗', '小猫', '小鸡'];

  // 用从登录页传过来的 userId，而不是 Supabase Auth
  late final String currentUserId;

  @override
  void initState() {
    super.initState();
    currentUserId = widget.userId;
    print("✅ 启动页登录状态：用户ID = $currentUserId");
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.ink),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          '合养小宠',
          style: TextStyle(color: AppColors.ink, fontWeight: FontWeight.bold),
        ),
        centerTitle: true,
      ),
      body: isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppColors.pinkDeep),
            )
          : SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '你要和谁一起养小宠？',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 15),
                  Wrap(
                    spacing: 15,
                    runSpacing: 10,
                    children: chars.map((char) {
                      return GestureDetector(
                        onTap: () {
                          setState(() {
                            selectedChar = char;
                          });
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: selectedChar == char
                                ? AppColors.pinkSoft
                                : Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: selectedChar == char
                                  ? AppColors.pinkDeep
                                  : Colors.transparent,
                              width: 2,
                            ),
                            boxShadow: const [
                              BoxShadow(
                                color: Colors.black12,
                                blurRadius: 2,
                                offset: Offset(0, 2),
                              ),
                            ],
                          ),
                          child: Text(
                            char,
                            style: TextStyle(
                              color: selectedChar == char
                                  ? AppColors.pinkDeep
                                  : AppColors.ink,
                              fontSize: 16,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 30),
                  const Text(
                    '你要养什么小宠？',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 15),
                  Wrap(
                    spacing: 15,
                    runSpacing: 10,
                    children: pets.map((pet) {
                      return GestureDetector(
                        onTap: () {
                          setState(() {
                            selectedPet = pet;
                          });
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: selectedPet == pet
                                ? AppColors.pinkSoft
                                : Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: selectedPet == pet
                                  ? AppColors.pinkDeep
                                  : Colors.transparent,
                              width: 2,
                            ),
                            boxShadow: const [
                              BoxShadow(
                                color: Colors.black12,
                                blurRadius: 2,
                                offset: Offset(0, 2),
                              ),
                            ],
                          ),
                          child: Text(
                            pet == '小狗'
                                ? '🐶 小狗'
                                : pet == '小猫'
                                ? '🐱 小猫'
                                : '🐤 小鸡',
                            style: TextStyle(
                              color: selectedPet == pet
                                  ? AppColors.pinkDeep
                                  : AppColors.ink,
                              fontSize: 16,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 40),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: (selectedChar != null && selectedPet != null)
                          ? () async {
                              setState(() => isLoading = true);
                              await initPetData(selectedChar!, selectedPet!);
                              if (mounted) {
                                Navigator.pushReplacement(
                                  context,
                                  MaterialPageRoute(
                                    builder: (context) => PetMainPage(
                                      selectedChar: selectedChar!,
                                      selectedPet: selectedPet!,
                                      userId: currentUserId,
                                    ),
                                  ),
                                );
                              }
                              setState(() => isLoading = false);
                            }
                          : null,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.pink,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadius.pill),
                        ),
                        elevation: 0,
                      ),
                      child: const Text(
                        '开始养宠',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Future<void> initPetData(String char, String pet) async {
    final supabase = Supabase.instance.client;
    // 直接用传过来的 userId，不再依赖 Supabase Auth
    print("🐛 初始化宠物时的用户ID：$currentUserId");

    try {
      final exist = await supabase
          .from(tablepets)
          .select()
          .eq('user_id', currentUserId)
          .maybeSingle();

      if (exist == null) {
        await supabase.from(tablepets).insert({
          'user_id': currentUserId,
          'pet_type': pet,
          'partner': char,
          'hunger': 100,
          'clean': 100,
          'mood': 100,
          'updated_at': DateTime.now().toIso8601String(),
        });
        print("✅ 宠物数据创建成功");
      } else {
        await supabase
            .from(tablepets)
            .update({
              'pet_type': pet,
              'partner': char,
              'updated_at': DateTime.now().toIso8601String(),
            })
            .eq('user_id', currentUserId);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('初始化失败：$e')));
      }
    }
  }
}
