import { Controller, Get, Module, ParseEnumPipe, Query } from '@nestjs/common';
import { ApiTags } from '@nestjs/swagger';
import { AppError, ErrorCode } from '../../common/errors';
import { Public, RateLimit } from '../../common/http';
import { SettingsService } from '../../common/infra';
import { APP_PLATFORMS, AppPlatform, AppRelease, DEFAULT_RELEASE, settingKey, STORE_URLS, updateStatus } from '../../domain/app-release';

/**
 * Public: the app asks on start and on resume whether it is up to date. No
 * account needed (a required update must reach people before they sign in).
 */
@ApiTags('app')
@Controller('v1/app')
export class AppReleaseController {
  constructor(private readonly settings: SettingsService) {}

  @Public() @RateLimit(60, 60) @Get('release')
  async release(@Query('platform', new ParseEnumPipe(APP_PLATFORMS)) platform: AppPlatform, @Query('build') build?: string) {
    const installed = build === undefined ? undefined : Number(build);
    if (installed !== undefined && (!Number.isInteger(installed) || installed < 0)) throw new AppError(ErrorCode.VALIDATION, 'build must be a whole number');
    const r = await this.settings.get<AppRelease>(settingKey(platform), DEFAULT_RELEASE);
    return {
      platform,
      latest: { version: r.version, build: r.build, releasedAt: r.releasedAt, notes: r.notes },
      minBuild: r.minBuild,
      storeUrl: STORE_URLS[platform],
      ...(installed === undefined ? {} : updateStatus(r, installed)),
    };
  }
}

@Module({ controllers: [AppReleaseController] })
export class AppReleaseModule {}
