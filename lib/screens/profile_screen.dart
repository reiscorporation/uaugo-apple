// ============================================================================
// profile_screen.dart — "Meu veículo"
//
// O que faz: Foto, marca, modelo, tipo (moto ou carro), cor do marcador e
//   consumo (km/l e preço do litro) para estimar gastos.
// Quem usa: HomeScreen e MapScreen.
// Onde mexer: Consumo: AppSettings.fuel.
// ============================================================================

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../logic/costs.dart';
import '../models/bike.dart';
import '../services/app_settings.dart';
import '../services/auth_service.dart';
import '../services/profile_service.dart';
import '../l10n/i18n.dart';
import '../widgets/money_input.dart';

/// "Meu veículo": foto, marca, modelo, tipo, eixos/reboque e cor do marcador.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, this.showView3d = false});

  /// Aberta pelo botão do 3D: já rola até "Visão no 3D".
  final bool showView3d;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

/// Estado da tela: veículo, foto nova, consumo.
class _ProfileScreenState extends State<ProfileScreen> {
  BikeProfile _b = const BikeProfile();
  BikeProfile get _bike => _b;
  set _bike(BikeProfile v) {
    _b = v;
    _changed();
  }

  Timer? _saveTimer;
  bool _dirty = false;
  final _modelCtrl = TextEditingController();
  final _plateCtrl = TextEditingController();
  File? _newPhoto;
  bool _loading = true;
  bool _saving = false;

  // Consumo e gastos (opcional; fica só no celular).
  late bool _fuelOn = AppSettings.instance.fuel.value.enabled;
  final _kmlCtrl = TextEditingController();
  final _priceCtrl = TextEditingController();
  // Elétrico / híbrido plug-in (12/11).
  late EnergyType _energy = AppSettings.instance.fuel.value.energy;
  final _kmkwhCtrl = TextEditingController();
  final _kwhPriceCtrl = TextEditingController();
  final _rangeCtrl = TextEditingController();

  final _view3dKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    final f = AppSettings.instance.fuel.value;
    if (f.kmPerLiter > 0) _kmlCtrl.text = formatDecimal(f.kmPerLiter);
    if (f.pricePerLiter > 0) _priceCtrl.text = MoneyInputFormatter.format(f.pricePerLiter);
    if (f.kmPerKwh > 0) _kmkwhCtrl.text = formatDecimal(f.kmPerKwh);
    if (f.pricePerKwh > 0) _kwhPriceCtrl.text = MoneyInputFormatter.format(f.pricePerKwh);
    if (f.evRangeKm > 0) _rangeCtrl.text = formatDecimal(f.evRangeKm);
    _loadAll();
  }

  Future<void> _loadAll() async {
    final b = await ProfileService.load();
    final plate = await ProfileService.loadPlate();
    if (!mounted) return;
    _modelCtrl.text = b.model;
    _plateCtrl.text = plate;
    setState(() {
      _bike = b;
      _loading = false;
    });
    for (final c in [_modelCtrl, _plateCtrl, _kmlCtrl, _priceCtrl, _kmkwhCtrl, _kwhPriceCtrl, _rangeCtrl]) {
      c.addListener(_changed);
    }
    if (widget.showView3d) WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToView3d());
  }

  /// Rola até "Visão no 3D" (a lista só monta o que está perto da tela:
  /// desce aos poucos até o item existir).
  Future<void> _scrollToView3d() async {
    for (var i = 0; i < 20 && mounted; i++) {
      final c = _view3dKey.currentContext;
      if (c != null) {
        await Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 350), alignment: 0.05);
        return;
      }
      if (!_scroll.hasClients) return;
      final pos = _scroll.position;
      if (pos.pixels >= pos.maxScrollExtent) return;
      _scroll.jumpTo((pos.pixels + 500).clamp(0, pos.maxScrollExtent));
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// "Visão no 3D" (28/11): painel (primeira pessoa) ou o veículo na estrada
  /// com a câmera atrás, como num videogame. Vale no celular e no Android Auto.
  Widget _view3dChooser(ThemeData theme) {
    final moto = _bike.style.isMoto;
    Widget card(String value, IconData icon, String title, String text) {
      return ValueListenableBuilder<String>(
        valueListenable: AppSettings.instance.view3d,
        builder: (_, cur, __) {
          final on = cur == value;
          return Expanded(
            child: Semantics(
              button: true,
              selected: on,
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => AppSettings.instance.setView3d(value),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 150),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    color: on ? theme.colorScheme.primaryContainer : theme.colorScheme.surfaceContainerHighest,
                    border: Border.all(
                        color: on ? theme.colorScheme.primary : Colors.transparent, width: 3),
                  ),
                  child: Column(children: [
                    Icon(icon, size: 44, color: on ? theme.colorScheme.primary : null),
                    const SizedBox(height: 8),
                    Text(title,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 4),
                    Text(text, textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
                    if (on) ...[
                      const SizedBox(height: 6),
                      Icon(Icons.check_circle, color: theme.colorScheme.primary),
                    ],
                  ]),
                ),
              ),
            ),
          );
        },
      );
    }

    return Column(key: _view3dKey, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(tr('Visão no 3D'), style: theme.textTheme.titleSmall),
      const SizedBox(height: 4),
      Text(tr('Como você quer se ver na estrada durante a navegação 3D.'),
          style: theme.textTheme.bodySmall),
      const SizedBox(height: 10),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        card('cockpit', Icons.sports_motorsports,
            moto ? tr('Painel da moto') : tr('Painel do veículo'),
            moto ? tr('Você vê o guidão, como quem pilota') : tr('Você vê o capô, como quem dirige')),
        const SizedBox(width: 12),
        card('chase', Icons.videogame_asset,
            moto ? tr('Moto na estrada') : tr('Veículo na estrada'),
            moto
                ? tr('Câmera atrás: sua moto igual à do mapa, na cor escolhida, inclinando nas curvas')
                : tr('Câmera atrás: seu veículo igual ao do mapa, andando na pista, na cor escolhida')),
      ]),
    ]);
  }

  /// Escolhe uma foto (câmera ou galeria), já reduzida para 600 px.
  Future<void> _pick(ImageSource source) async {
    final x = await ImagePicker().pickImage(
      source: source,
      maxWidth: 600,
      maxHeight: 600,
      imageQuality: 80,
    );
    if (x == null) return;
    setState(() => _newPhoto = File(x.path));
    await _savePhotoNow();
  }

  /// A foto vale na hora (não precisa tocar em Salvar): envia a nova (ou
  /// apaga, se removida) e grava só a foto no perfil salvo.
  Future<void> _savePhotoNow() async {
    setState(() => _saving = true);
    try {
      final saved = await ProfileService.load();
      String? url;
      if (_newPhoto != null) {
        final uid = await AuthService.ensureSignedIn();
        url = await ProfileService.uploadPhoto(uid, _newPhoto!,
            oldUrl: saved.photoUrl);
      } else if (saved.photoUrl != null) {
        await ProfileService.deletePhoto(saved.photoUrl);
      }
      await ProfileService.save(
          saved.copyWith(photoUrl: url, clearPhoto: url == null));
      if (!mounted) return;
      setState(() {
        _bike = _bike.copyWith(photoUrl: url, clearPhoto: url == null);
        _newPhoto = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(url == null ? tr('Foto removida') : tr('Foto salva'))));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(tr('Não foi possível salvar: {0}', [e]))));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Mudou algo: salva logo depois (dá tempo de terminar de digitar).
  void _changed() {
    if (_loading) return;
    _dirty = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 1200), _save);
  }

  /// Salva o veículo e o consumo. A foto já foi salva por _savePhotoNow.
  Future<void> _save() async {
    _saveTimer?.cancel();
    if (!_dirty) return;
    _dirty = false;
    try {
      final saved = await ProfileService.load();
      await ProfileService.save(_bike.copyWith(
        model: _modelCtrl.text.trim(),
        photoUrl: saved.photoUrl,
        clearPhoto: saved.photoUrl == null,
      ));
      await ProfileService.savePlate(_plateCtrl.text);
      await AppSettings.instance.setFuel(FuelPrefs(
        enabled: _fuelOn,
        kmPerLiter: parseDecimal(_kmlCtrl.text) ?? 0,
        pricePerLiter: parseDecimal(_priceCtrl.text) ?? 0,
        energy: _energy,
        kmPerKwh: parseDecimal(_kmkwhCtrl.text) ?? 0,
        pricePerKwh: parseDecimal(_kwhPriceCtrl.text) ?? 0,
        evRangeKm: parseDecimal(_rangeCtrl.text) ?? 0,
      ));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(tr('Não foi possível salvar: {0}', [e]))));
      }
    }
  }

  /// Saindo da tela: grava o que faltou e devolve o veículo para quem abriu.
  Future<void> _leave() async {
    await _save();
    if (mounted) Navigator.pop(context, await ProfileService.load());
  }

  ImageProvider? get _photo {
    if (_newPhoto != null) return FileImage(_newPhoto!);
    if (_bike.photoUrl != null) return NetworkImage(_bike.photoUrl!);
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = Color(_bike.color);
    final photo = _photo;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
      appBar: AppBar(
          title: Text(tr('Meu veículo'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(controller: _scroll, padding: const EdgeInsets.all(20), children: [
              Center(
                child: Container(
                  width: 150,
                  height: 150,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: color,
                    border: Border.all(color: Colors.white, width: 4),
                    image: photo == null
                        ? null
                        : DecorationImage(image: photo, fit: BoxFit.cover),
                  ),
                  child: photo == null
                      ? Icon(_bike.style.icon,
                          size: 80,
                          color: color.computeLuminance() > 0.6
                              ? Colors.black
                              : Colors.white)
                      : null,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _pick(ImageSource.camera),
                    icon: const Icon(Icons.photo_camera),
                    label: Text(tr('Câmera')),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _pick(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library),
                    label: Text(tr('Galeria')),
                  ),
                  if (photo != null)
                    TextButton(
                      onPressed: _saving
                          ? null
                          : () {
                              setState(() {
                                _newPhoto = null;
                                _bike = _bike.copyWith(clearPhoto: true);
                              });
                              _savePhotoNow();
                            },
                      child: Text(tr('Remover foto')),
                    ),
                ],
              ),
              Text(
                tr('Use uma foto do seu veículo. Ela aparece no mapa para todo o comboio.'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 24),
              Text(tr('Tipo (vira o ícone quando não há foto e define o pedágio)'),
                  style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final s in BikeStyle.values)
                  ChoiceChip(
                    avatar: Icon(s.icon, size: 18),
                    label: Text(s.label),
                    selected: _bike.style == s,
                    onSelected: (_) =>
                        setState(() => _bike = _bike.copyWith(style: s)),
                  ),
              ]),
              // Pedágio: pesados pagam pelo nº de eixos; carro, pelo reboque.
              if (_bike.style.isHeavy) ...[
                const SizedBox(height: 20),
                Text(tr('Eixos (contando o reboque, se houver)'),
                    style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (var n = 2; n <= 9; n++)
                    ChoiceChip(
                      label: Text('$n'),
                      selected: (_bike.axles ?? _bike.style.defaultAxles) == n,
                      onSelected: (_) =>
                          setState(() => _bike = _bike.copyWith(axles: n)),
                    ),
                ]),
              ] else if (_bike.style.isCar) ...[
                const SizedBox(height: 20),
                Text(tr('Reboque'), style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final (n, label) in [(0, tr('Sem reboque')), (1, tr('1 eixo')), (2, tr('2 eixos'))])
                    ChoiceChip(
                      label: Text(label),
                      selected: _bike.trailerAxles == n,
                      onSelected: (_) =>
                          setState(() => _bike = _bike.copyWith(trailerAxles: n)),
                    ),
                ]),
              ],
              const SizedBox(height: 20),
              Text(tr('Marca'), style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final b in _bike.style.brands)
                  ChoiceChip(
                    label: Text(b),
                    selected: _bike.brand == b,
                    onSelected: (_) =>
                        setState(() => _bike = _bike.copyWith(brand: b)),
                  ),
              ]),
              const SizedBox(height: 20),
              TextField(
                controller: _modelCtrl,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  labelText: tr('Modelo'),
                  hintText: tr('Versys 650'),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _plateCtrl,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  labelText: tr('Placa (opcional)'),
                  hintText: 'ABC1D23',
                  helperText: tr('Fica só no seu celular. Serve para avisar do rodízio de São Paulo quando a rota passar pelo centro expandido.'),
                  helperMaxLines: 2,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 20),
              Text(tr('Cor do marcador'), style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(spacing: 10, runSpacing: 10, children: [
                for (final c in bikeColors)
                  GestureDetector(
                    onTap: () =>
                        setState(() => _bike = _bike.copyWith(color: c)),
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: Color(c),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _bike.color == c
                              ? theme.colorScheme.primary
                              : Colors.white24,
                          width: _bike.color == c ? 4 : 1,
                        ),
                      ),
                    ),
                  ),
              ]),
              const SizedBox(height: 24),
              if (AppSettings.view3dChoice) ...[
                _view3dChooser(theme),
                const SizedBox(height: 24),
              ],
              // Consumo e gastos (opcional).
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('Calcular consumo e gastos da viagem')),
                subtitle: Text(
                    tr('Mostra o combustível estimado de cada rota e permite registrar abastecimentos e gastos. Fica só no seu celular.')),
                value: _fuelOn,
                onChanged: (v) {
                  setState(() => _fuelOn = v);
                  _changed();
                },
              ),
              // Tipo de energia: combustão, elétrico, híbrido ou plug-in.
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final e in EnergyType.values)
                    ChoiceChip(
                      avatar: Text(switch (e) {
                        EnergyType.combustion => '⛽',
                        EnergyType.electric => '⚡',
                        EnergyType.hybrid => '🔋',
                        EnergyType.phev => '🔌',
                      }),
                      label: Text(e.label),
                      selected: _energy == e,
                      onSelected: (_) {
                        setState(() => _energy = e);
                        _changed();
                      },
                    ),
                ]),
              ),
              if (_energy.plugs)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(tr('Eletropostos aparecem no mapa ao longo da rota.'),
                      style: theme.textTheme.bodySmall),
                ),
              if (_fuelOn && _energy.plugs) ...[
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _kmkwhCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: tr('Consumo'),
                        suffixText: 'km/kWh',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _kwhPriceCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [MoneyInputFormatter()],
                      decoration: InputDecoration(
                        labelText: tr('kWh'),
                        prefixText: 'R\$ ',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                ]),
                const SizedBox(height: 12),
              ],
              if (_fuelOn && _energy == EnergyType.phev) ...[
                TextField(
                  controller: _rangeCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: tr('Autonomia elétrica'),
                    helperText: tr('Km só na bateria; depois usa combustível'),
                    helperMaxLines: 2,
                    suffixText: 'km',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (_fuelOn && _energy.usesFuel)
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _kmlCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: tr('Consumo médio'),
                        suffixText: 'km/l',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _priceCtrl,
                      // Centavos automáticos: 629 → 6,29.
                      keyboardType: TextInputType.number,
                      inputFormatters: [MoneyInputFormatter()],
                      decoration: InputDecoration(
                        labelText: tr('Preço do litro'),
                        prefixText: 'R\$ ',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ]),
              const SizedBox(height: 16),
              Text(tr('As alterações são salvas automaticamente.'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall),
              const SizedBox(height: 24),
            ]),
      ),
    );
  }
}
