<?php
// PRZYKŁADOWA konfiguracja. Skopiuj do konfiguracja.php i opisz własne strony.
// konfiguracja.php jest w .gitignore - prawdziwe dane serwera nie trafiają do repozytorium.
//
// Odczyt obejmuje wszystkie wymienione strony. Zapis - tylko te z 'zapis' => true.

return [
    'strony' => [
        'app.przyklad.pl'     => ['uzytkownik' => 'przyklad-app',   'php' => '8.4', 'rodzaj' => 'laravel',   'zapis' => true],
        'panel.przyklad.pl'   => ['uzytkownik' => 'przyklad-panel', 'php' => '8.4', 'rodzaj' => 'laravel',   'zapis' => true],
        'www.przyklad.pl'     => ['uzytkownik' => 'przyklad-www',   'php' => '8.3', 'rodzaj' => 'wordpress', 'zapis' => false],
        'sklep.przyklad.pl'   => ['uzytkownik' => 'przyklad-sklep', 'php' => '8.3', 'rodzaj' => 'wordpress', 'zapis' => false],
    ],

    // Jedyne polecenie, które serwer MCP może uruchomić jako użytkownik strony.
    // Sam skrypt sprawdza, czy akcja jest na liście - sudoers nie wpuszcza niczego innego.
    'wykonawca' => '/usr/local/libexec/mcp-akcja',

    // Osoby, które mogą korzystać z serwera. Klucz = token, wartość = opis w logu.
    // Tokeny wpisuje sudo mcp-token-dodaj, nie ten plik.
    'adres'        => 'https://mcp.przyklad.pl',
    'baza'         => '/home/mcp/oauth.sqlite',
    'plik_tokenow' => '/home/mcp/tokeny.json',
    'log'          => '/home/mcp/logs/mcp.log',
];
