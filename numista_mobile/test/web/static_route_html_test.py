import os
import unittest

MOBILE_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))


class TestStaticCatalogHtml(unittest.TestCase):
    def test_per_coin_html_exists_and_has_canonical(self):
        coin_path = os.path.join(
            MOBILE_ROOT, 'build', 'web', 'catalog', 'NAC1.CN.US.1D.MORGANSILV.1921.P.BASE.3', 'index.html'
        )
        self.assertTrue(os.path.exists(coin_path), "Per-coin static HTML must exist for 1921 Morgan")
        with open(coin_path, 'r', encoding='utf-8') as f:
            content = f.read()
        self.assertIn(
            '<link rel="canonical" href="https://numista.ai/catalog/NAC1.CN.US.1D.MORGANSILV.1921.P.BASE.3"',
            content,
        )
        self.assertIn(
            '<meta property="og:title" content="Numista.AI Reference Catalog – 1921-P Morgan Silver Dollars"',
            content,
        )
        self.assertIn('<base href="/"', content)
        # v2.0: primary_image is null on 1921-P Morgan; og:image and twitter:image MUST be omitted
        self.assertNotIn('<meta property="og:image"', content)
        self.assertNotIn('<meta name="twitter:image"', content)

    def test_catalog_root_html_exists(self):
        root_path = os.path.join(MOBILE_ROOT, 'build', 'web', 'catalog', 'index.html')
        self.assertTrue(os.path.exists(root_path), "Catalog root static HTML must exist")
        with open(root_path, 'r', encoding='utf-8') as f:
            content = f.read()
        self.assertIn('<link rel="canonical" href="https://numista.ai/catalog"', content)

    def test_pricing_html_exists(self):
        pricing_path = os.path.join(MOBILE_ROOT, 'build', 'web', 'pricing', 'index.html')
        self.assertTrue(os.path.exists(pricing_path), "Pricing static HTML must exist")
        with open(pricing_path, 'r', encoding='utf-8') as f:
            content = f.read()
        self.assertIn('<link rel="canonical" href="https://numista.ai/pricing"', content)
        self.assertNotIn('$30 / 6 months', content)
        self.assertNotIn('2027', content)

    def test_catalog_deep_link_rewrite_uses_index_html(self):
        """ /catalog/** must load the app. catalog_unknown.html is not a rewrite target. """
        import json
        firebase_path = os.path.join(MOBILE_ROOT, 'firebase.json')
        with open(firebase_path, 'r', encoding='utf-8') as f:
            config = json.load(f)
        rewrites = config['hosting']['rewrites']
        catalog = next(r for r in rewrites if r.get('source') == '/catalog/**')
        self.assertEqual(catalog['destination'], '/index.html')
        web_index = os.path.join(MOBILE_ROOT, 'web', 'index.html')
        self.assertTrue(os.path.exists(web_index), 'index.html must exist in web/ so the build can copy it')
        built_root = os.path.join(MOBILE_ROOT, 'build', 'web')
        if os.path.isdir(built_root):
            self.assertTrue(os.path.exists(os.path.join(built_root, 'index.html')))
        for rewrite in rewrites:
            dest = rewrite.get('destination')
            if not isinstance(dest, str):
                continue
            rel = dest[1:] if dest.startswith('/') else dest
            self.assertTrue(
                os.path.exists(os.path.join(MOBILE_ROOT, 'web', rel)),
                f'rewrite destination {dest} is missing from web/',
            )
            if os.path.isdir(built_root):
                self.assertTrue(
                    os.path.exists(os.path.join(built_root, rel)),
                    f'rewrite destination {dest} is missing from build/web',
                )


if __name__ == '__main__':
    unittest.main()
