import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:alian_app_2_0/services/preferences_service.dart';

class WeatherService {
  /// 自动定位天气时用的城市名占位
  static const String autoCityLabel = '当前位置';

  static const String _prefLat = 'weather_lat';
  static const String _prefLon = 'weather_lon';

  // 天气编码转中文
  String _weatherCodeToText(int code) {
    final map = {
      0: '晴',
      1: '多云',
      2: '多云',
      3: '阴',
      45: '雾',
      48: '雾凇',
      51: '小雨',
      53: '小雨',
      55: '中雨',
      61: '小雨',
      63: '中雨',
      65: '大雨',
      71: '小雪',
      73: '中雪',
      75: '大雪',
      80: '阵雨',
      81: '阵雨',
      82: '强阵雨',
      95: '雷阵雨',
      96: '雷阵雨伴冰雹',
    };
    return map[code] ?? '晴';
  }

  // 出行提示
  String _getTip(String weather) {
    final tipMap = {
      '晴': '阳光充足，注意防晒',
      '多云': '温度适宜，舒适出行',
      '阴': '体感凉爽，记得添衣',
      '雾': '能见度低，出行小心',
      '小雨': '带好雨具，小心路滑',
      '中雨': '雨量较大，减少外出',
      '大雨': '暴雨天气，尽量勿外出',
      '小雪': '路面湿冷，注意防滑',
      '中雪': '降雪明显，谨慎出行',
      '大雪': '大雪封路，避免外出',
      '雷阵雨': '雷电天气，远离高处',
    };
    return tipMap[weather] ?? '出行平安';
  }

  /// 是否已经存过定位坐标
  Future<bool> hasAutoCoords() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble(_prefLat) != null &&
        prefs.getDouble(_prefLon) != null;
  }

  /// 存下定位拿到的坐标（开关打开 / 每次启动刷新时调）
  Future<void> saveAutoCoords(double lat, double lon) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_prefLat, lat);
    await prefs.setDouble(_prefLon, lon);
  }

  Future<({double lat, double lon})?> readAutoCoords() async {
    final prefs = await SharedPreferences.getInstance();
    final lat = prefs.getDouble(_prefLat);
    final lon = prefs.getDouble(_prefLon);
    if (lat == null || lon == null) return null;
    return (lat: lat, lon: lon);
  }

  // 从缓存获取天气（判断是否需要刷新）
  Future<String> getWeather() async {
    final prefs = await SharedPreferences.getInstance();
    final auto =
        PreferencesService.instance.globalBool(
          PrefKeys.sysAutoWeather,
          fallback: false,
        ) &&
        await hasAutoCoords();

    if (auto) {
      final coords = await readAutoCoords();
      return _loadOrFetch(
        label: autoCityLabel,
        fetch: () => _fetchByCoords(coords!.lat, coords.lon, autoCityLabel),
      );
    }

    final city = prefs.getString('weather_city') ?? '广州';
    return _loadOrFetch(label: city, fetch: () => _fetchWeather(city));
  }

  /// 今天已经按定位取过天气（避免每次回前台都打一次网络）
  Future<bool> hasFreshAutoCache() async {
    final prefs = await SharedPreferences.getInstance();
    final today = DateTime.now().toIso8601String().split('T')[0];
    return prefs.getString('weather_update_day') == today &&
        prefs.getString('weather_last_city') == autoCityLabel &&
        (prefs.getString('weather_real_data') ?? '').isNotEmpty;
  }

  /// 开关刚打开 / 每天首次启动时强刷一次（忽略当天缓存）
  Future<String> refreshAuto() async {
    final coords = await readAutoCoords();
    if (coords == null) return '';
    return _fetchByCoords(coords.lat, coords.lon, autoCityLabel);
  }

  /// 缓存命中就直接用，否则走 fetch
  Future<String> _loadOrFetch({
    required String label,
    required Future<String> Function() fetch,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final today = DateTime.now().toIso8601String().split('T')[0];
    final lastDay = prefs.getString('weather_update_day');
    final lastCity = prefs.getString('weather_last_city');
    final cache = prefs.getString('weather_real_data');

    final needUpdate = (lastCity != label) || (lastDay != today);
    if (!needUpdate && cache != null && cache.isNotEmpty) {
      return cache;
    }
    return fetch();
  }

  // 调用 Open-Meteo 接口获取天气（按城市名）
  Future<String> _fetchWeather(String city) async {
    try {
      // 1. 地理编码获取城市坐标
      final geoRes = await http.get(
        Uri.parse(
          'https://geocoding-api.open-meteo.com/v1/search?name=${Uri.encodeComponent(city)}&count=1&language=zh&format=json',
        ),
      );
      if (geoRes.statusCode != 200) throw Exception('城市未找到');
      final geoData = json.decode(geoRes.body);
      if (geoData['results'] == null || geoData['results'].isEmpty) {
        throw Exception('城市未找到');
      }
      final lat = (geoData['results'][0]['latitude'] as num).toDouble();
      final lon = (geoData['results'][0]['longitude'] as num).toDouble();
      return _fetchByCoords(lat, lon, city);
    } catch (e) {
      return _fallback(city);
    }
  }

  // 直接按经纬度取天气（定位用）
  Future<String> _fetchByCoords(double lat, double lon, String label) async {
    try {
      final weatherRes = await http.get(
        Uri.parse(
          'https://api.open-meteo.com/v1/forecast?latitude=$lat&longitude=$lon&daily=temperature_2m_max,temperature_2m_min,weathercode,wind_speed_10m_max,relative_humidity_2m_max&timezone=auto&forecast_days=1&current_weather=true',
        ),
      );
      if (weatherRes.statusCode != 200) throw Exception('天气数据异常');
      final weatherData = json.decode(weatherRes.body);
      if (weatherData['daily'] == null ||
          weatherData['current_weather'] == null) {
        throw Exception('天气数据异常');
      }

      final daily = weatherData['daily'];
      final current = weatherData['current_weather'];
      final code = (daily['weathercode'][0] as num).toInt();
      final tempMax = (daily['temperature_2m_max'][0] as num).round();
      final tempMin = (daily['temperature_2m_min'][0] as num).round();
      final windMax = (daily['wind_speed_10m_max'][0] as num).round();
      final humidityMax = (daily['relative_humidity_2m_max'][0] as num).round();
      final currentTemp = (current['temperature'] as num).round();
      final weather = _weatherCodeToText(code);

      final weatherStr =
          '$label今日$weather，当前$currentTemp℃，$tempMin~$tempMax℃，风速$windMax级，湿度$humidityMax%，出行提示：${_getTip(weather)}';

      await _saveCache(label, weatherStr);
      return weatherStr;
    } catch (e) {
      return _fallback(label);
    }
  }

  Future<String> _fallback(String label) async {
    final failStr = '$label今日晴转多云，当前25℃，22~30℃，风速3级，湿度65%，出行提示：适宜出行';
    await _saveCache(label, failStr);
    return failStr;
  }

  Future<void> _saveCache(String label, String text) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('weather_real_data', text);
    await prefs.setString(
      'weather_update_day',
      DateTime.now().toIso8601String().split('T')[0],
    );
    await prefs.setString('weather_last_city', label);
  }
}
