# Motor de rotas (Valhalla) pronto para iPhone, para a rota sem internet.
# Projeto github.com/Rallista/valhalla-mobile, licença MIT. Exige iOS 16.4.
# Ao trocar a versão, copie o checksum do Package.swift dela.
Pod::Spec.new do |s|
  s.name = 'ValhallaWrapper'
  s.version = '0.6.6'
  s.summary = 'Valhalla para iOS (binário do valhalla-mobile)'
  s.homepage = 'https://github.com/Rallista/valhalla-mobile'
  s.license = { :type => 'MIT' }
  s.author = 'Rallista'
  s.source = {
    :http => "https://github.com/Rallista/valhalla-mobile/releases/download/#{s.version}/valhalla-wrapper.xcframework.zip",
    :sha256 => 'b28e73f6d314fa7fea9f27f1ce8683867f3afec920411d35dddeb8419bbc5518',
    :flatten => false
  }
  s.platform = :ios, '16.4'
  s.vendored_frameworks = 'valhalla-wrapper.xcframework'
  s.libraries = 'z', 'c++'
end
