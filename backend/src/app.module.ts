import { BullModule } from '@nestjs/bullmq';
import { Controller, Get, Inject, MiddlewareConsumer, Module, NestModule } from '@nestjs/common';
import { APP_FILTER, APP_GUARD } from '@nestjs/core';
import { JwtModule } from '@nestjs/jwt';
import { ApiTags } from '@nestjs/swagger';
import Redis from 'ioredis';
import { ENV, Env } from './config/env';
import { AllExceptionsFilter, AuthGuard, Public, RequestContextMiddleware } from './common/http';
import { InfraModule, PrismaService, REDIS } from './common/infra';
import { AdminModule } from './modules/admin/admin.module';
import { AppReleaseModule } from './modules/app/app-release.module';
import { BoostsModule } from './modules/boosts/boosts.module';
import { AuthModule } from './modules/auth/auth.module';
import { MapModule } from './modules/map/map.module';
import { MatchingModule } from './modules/matching/matching.module';
import { AutomationModule } from './modules/automation/automation.module';
import { OpsModule } from './modules/ops/ops.module';
import { NetworkGuard, NetworkModule } from './modules/network/network.module';
import { MediaModule } from './modules/media/media.module';
import { PaymentsModule } from './modules/payments/payments.module';
import { IntegrityModule } from './modules/integrity/integrity.module';
import { SubscriptionsModule } from './modules/subscriptions/subscriptions.module';
import { MessagingModule } from './modules/messaging/messaging.module';
import { RequestsModule } from './modules/requests/requests.module';
import { NearbyModule } from './modules/nearby/nearby.module';
import { CompatModule } from './modules/compat/compat.module';
import { NotificationsModule } from './modules/notifications/notifications.module';
import { ProfilesModule } from './modules/profiles/profiles.module';
import { QuotasModule } from './modules/quotas/quotas.module';
import { SafetyModule } from './modules/safety/safety.module';
import { SupportModule } from './modules/support/support.module';
import { VerificationModule } from './modules/verification/verification.module';

@ApiTags('health')
@Controller('health')
export class HealthController {
  constructor(private readonly prisma: PrismaService, @Inject(REDIS) private readonly redis: Redis) {}

  @Public() @Get('live')
  live() {
    return { status: 'ok' };
  }

  @Public() @Get('ready')
  async ready() {
    await this.prisma.$queryRaw`SELECT 1`;
    await this.redis.ping();
    return { status: 'ok' };
  }
}

export const bullConnection = {
  inject: [ENV],
  useFactory: (env: Env) => {
    const u = new URL(env.REDIS_URL);
    return { connection: { host: u.hostname, port: Number(u.port || 6379), password: u.password || undefined, tls: u.protocol === 'rediss:' ? {} : undefined } };
  },
};

@Module({
  imports: [
    InfraModule,
    BullModule.forRootAsync(bullConnection),
    NetworkModule,
    JwtModule.register({}),
    QuotasModule,
    NotificationsModule,
    IntegrityModule,
    AuthModule,
    ProfilesModule,
    MediaModule,
    VerificationModule,
    SupportModule,
    MatchingModule,
    MapModule,
    AutomationModule,
    OpsModule,
    BoostsModule,
    MessagingModule,
    RequestsModule,
    NearbyModule,
    CompatModule,
    PaymentsModule,
    SubscriptionsModule,
    SafetyModule,
    AdminModule,
    AppReleaseModule,
  ],
  controllers: [HealthController],
  providers: [
    { provide: APP_GUARD, useClass: AuthGuard },
    // after authentication: VPN / Tor / proxy / data-center / script traffic (the team's exemption needs to know who it is)
    { provide: APP_GUARD, useExisting: NetworkGuard },
    { provide: APP_FILTER, useClass: AllExceptionsFilter },
  ],
})
export class AppModule implements NestModule {
  configure(consumer: MiddlewareConsumer) {
    consumer.apply(RequestContextMiddleware).forRoutes('{*splat}');
  }
}
