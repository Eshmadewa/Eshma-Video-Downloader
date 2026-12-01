"""Keep upstream Instagram extraction; retry a curl timeout over verified HTTPS."""
from yt_dlp.extractor.instagram import InstagramIE
from yt_dlp.utils import ExtractorError


class InstagramWindowsHttpsIE(InstagramIE, plugin_name='eshma_https'):
    _eshma_standard_https = False

    def _download_webpage_handle(self, *args, **kwargs):
        if self._eshma_standard_https:
            kwargs['impersonate'] = None
        try:
            return super()._download_webpage_handle(*args, **kwargs)
        except ExtractorError as error:
            if not kwargs.get('impersonate') or 'curl: (28)' not in str(error):
                raise
            self._eshma_standard_https = True
            self.report_warning('Curl connection timed out; retrying with standard HTTPS')
            kwargs['impersonate'] = None
            return super()._download_webpage_handle(*args, **kwargs)
