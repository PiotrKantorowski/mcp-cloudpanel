<?php
// Skopiuj ten plik na serwerze jako konfiguracja.php i wypełnij własnymi wartościami.
// konfiguracja.php jest w .gitignore - prawdziwa mapa stron nie ma prawa trafić do repozytorium.

return [
    // Mapa stron. Odczyt obejmuje wszystkie, zapis tylko te z 'zapis' => true.
    // Logi tylko tam, gdzie 'logi' => true: ich treść trafia do dostawcy modelu, a mogą być w niej dane klientów.
    // Użytkownik musi się zgadzać z kontem systemowym strony - to jako ono
    // uruchamiany jest wykonawca.
    'strony' => [
        'sklep.przyklad.pl'    => ['uzytkownik' => 'przyklad-sklep', 'php' => '8.4', 'rodzaj' => 'laravel',   'zapis' => true, 'logi' => true],
        'wizytowka.przyklad.pl'=> ['uzytkownik' => 'przyklad-wizyt', 'php' => '8.4', 'rodzaj' => 'php',       'zapis' => false],
        'blog.przyklad.pl'     => ['uzytkownik' => 'przyklad-blog',  'php' => '8.3', 'rodzaj' => 'wordpress', 'zapis' => false],
    ],

    // Jedyne polecenie, które serwer MCP może uruchomić jako użytkownik strony.
    'wykonawca' => '/usr/local/libexec/mcp-akcja',

    'adres'        => 'https://mcp.przyklad.pl',
    'baza'         => '/home/mcp/oauth.sqlite',
    'plik_tokenow' => '/home/mcp/tokeny.json',
    'log'          => '/home/mcp/logs/mcp.log',

    // Czy token osobisty działa też wprost jako Authorization: Bearer.
    // true  - wygodne przy sprawdzaniu curlem, ale to poświadczenie bezterminowe,
    //         bez rotacji i bez możliwości unieważnienia pojedynczej sesji.
    // false - do serwera wchodzi się wyłącznie przez OAuth; token osobisty służy
    //         już tylko do potwierdzenia tożsamości na ekranie zgody.
    // Zalecenie: po zakończeniu konfiguracji przestawić na false.
    'token_osobisty_jako_bearer' => true,
];
