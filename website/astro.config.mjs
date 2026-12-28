// @ts-check
import { defineConfig } from 'astro/config';
import starlight from '@astrojs/starlight';
import { unified } from '@astrojs/markdown-remark';

// Served from https://endigo.github.io/flutter_pdfview/. With a custom domain,
// set SITE to it and BASE to '/'.
const SITE = process.env.SITE ?? 'https://endigo.github.io';
const BASE = process.env.BASE ?? '/flutter_pdfview';

/**
 * Pages link to each other from the site root (`/guides/text-layer/`). This
 * puts BASE in front of those links, in Markdown and in component props, so
 * the pages do not need to know where the site is served.
 */
function remarkBaseLinks() {
	const prefix = BASE.replace(/\/$/, '');
	const fix = (/** @type {unknown} */ url) =>
		typeof url === 'string' && prefix && url.startsWith('/') && !url.startsWith('//') && !url.startsWith(prefix + '/')
			? prefix + url
			: url;
	/** @param {any} node */
	const walk = (node) => {
		if (node.type === 'link' || node.type === 'definition' || node.type === 'image') node.url = fix(node.url);
		if (node.type?.startsWith('mdxJsx') && Array.isArray(node.attributes)) {
			for (const attribute of node.attributes) {
				if (['href', 'src', 'link'].includes(attribute.name)) attribute.value = fix(attribute.value);
			}
		}
		node.children?.forEach(walk);
	};
	return (/** @type {any} */ tree) => walk(tree);
}

export default defineConfig({
	site: SITE,
	base: BASE,
	markdown: { processor: unified({ remarkPlugins: [remarkBaseLinks] }) },
	integrations: [
		starlight({
			title: 'flutter_pdfview',
			description:
				'PDF viewer for Flutter on iOS, Android, web, macOS, Windows and Linux: PDFKit, androidx.pdf and a Rust renderer behind one widget.',
			social: [
				{ icon: 'github', label: 'GitHub', href: 'https://github.com/endigo/flutter_pdfview' },
			],
			editLink: { baseUrl: 'https://github.com/endigo/flutter_pdfview/edit/main/website/' },
			lastUpdated: true,
			customCss: ['./src/styles/custom.css'],
			sidebar: [
				{
					label: 'Start here',
					items: [
						{ label: 'Installation', slug: 'start/installation' },
						{ label: 'Quick start', slug: 'start/quick-start' },
						{ label: 'Migrating from 1.x', slug: 'start/migrating' },
						{ label: 'Compared with others', slug: 'start/comparison' },
						{ label: 'Live demo', link: '/demo/', attrs: { target: '_blank' }, badge: { text: 'Web', variant: 'tip' } },
					],
				},
				{
					label: 'Guides',
					items: [
						{ label: 'Loading documents', slug: 'guides/loading-documents' },
						{ label: 'Downloads and caching', slug: 'guides/downloads' },
						{ label: 'Navigating and zooming', slug: 'guides/navigation' },
						{ label: 'Reader controls', slug: 'guides/reader-controls' },
						{ label: 'Page layout', slug: 'guides/page-layout' },
						{ label: 'Colors and spacing', slug: 'guides/appearance' },
						{ label: 'Contents (outline)', slug: 'guides/outline' },
						{ label: 'Fonts for other scripts', slug: 'guides/fonts' },
						{ label: 'Passwords', slug: 'guides/passwords' },
						{ label: 'Text layer', slug: 'guides/text-layer' },
						{ label: 'Text of a page', slug: 'guides/page-text' },
						{ label: 'Highlights and markers', slug: 'guides/annotations' },
						{ label: 'Widgets on pages', slug: 'guides/page-widgets' },
						{ label: 'Pages as images', slug: 'guides/pages-as-images' },
						{ label: 'Taps and gestures', slug: 'guides/gestures' },
					],
				},
				{
					label: 'Platforms',
					items: [
						{ label: 'Android engines', slug: 'platforms/android' },
						{ label: 'iOS', slug: 'platforms/ios' },
						{ label: 'Web and desktop', slug: 'platforms/web-desktop' },
					],
				},
				{
					label: 'Reference',
					items: [
						{ label: 'PDFView options', slug: 'reference/options' },
						{ label: 'PDFViewController', slug: 'reference/controller' },
						{ label: 'API docs', link: 'https://pub.dev/documentation/flutter_pdfview/latest/', attrs: { target: '_blank' } },
						{ label: 'Changelog', link: 'https://github.com/endigo/flutter_pdfview/blob/main/packages/flutter_pdfview/CHANGELOG.md', attrs: { target: '_blank' } },
					],
				},
				{
					label: 'Help',
					items: [
						{ label: 'Troubleshooting', slug: 'help/troubleshooting' },
						{ label: 'Form fields', slug: 'help/forms' },
						{ label: 'Limitations', slug: 'help/limitations' },
					],
				},
				{
					label: 'Project',
					items: [
						{ label: 'Roadmap', slug: 'project/roadmap' },
						{ label: 'How it is built', slug: 'project/architecture' },
						{ label: 'Contributing', slug: 'project/contributing' },
					],
				},
			],
		}),
	],
});
